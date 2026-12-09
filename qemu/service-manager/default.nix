{ config, lib, pkgs, ... }:

let
  cfg                = config.virtualisation.qemu.manager;
  imageDirectory     = cfg.imageDirectory;
  baseImageDirectory = cfg.baseImageDirectory;
  helpers            = import ./helpers.nix { inherit lib pkgs; };

  # per-vm runtime directory, created by systemd and removed when the unit stops
  runtimeDirectory = name: "qemu-vm/${name}";
  consoleSocket    = name: "/run/${runtimeDirectory name}/console.sock";
  qmpSocket        = name: "/run/${runtimeDirectory name}/qmp.sock";

  enabledServices = lib.filterAttrs (_: v: v.enable) cfg.services;
  tapNames        = lib.concatLists (lib.mapAttrsToList (name: v:
                     lib.imap0 (idx: _: helpers.tapName name idx) v.hostBridges) enabledServices);

  hostBridgeNames = lib.unique (lib.flatten (lib.mapAttrsToList (_: v: v.hostBridges) cfg.services));
  pciAddresses    = lib.unique (lib.flatten (lib.mapAttrsToList (_: v:
                     lib.map (h: h.address) v.pciHosts) cfg.services));
in {
  config = lib.mkIf (cfg.services != {}) {
    virtualisation.base.enable = true;

    assertions = lib.mapAttrsToList (name: v: {
      assertion = !v.enable || lib.all (slot: slot <= helpers.lastSlot) (lib.attrValues (helpers.pciSlots v));
      message   = "virtualisation.qemu.manager.services.${name}: more pci devices than free slots (0x02-0x1e) on pcie.0";
    }) cfg.services ++ [
      {
        assertion = lib.unique tapNames == tapNames && lib.all (t: !(builtins.elem t hostBridgeNames) && builtins.stringLength t <= 15) tapNames;
        message   = "virtualisation.qemu.manager: tap names (first 12 characters of the vm name, a dash, the nic index) must be unique, at most 15 characters and differ from every bridge: ${lib.concatStringsSep ", " tapNames}";
      }
    ];

    # no vm unit uses the bridge helper; it stays installed so that switching
    # back to an older generation finds what that generation's vm units need
    security.wrappers.qemu-bridge-helper = {
      setuid = true;
      owner  = "root";
      group  = "root";
      source = "${pkgs.qemu}/libexec/qemu-bridge-helper";
    };
    environment.etc."qemu/bridge.conf".text = lib.concatMapStringsSep "\n" (br: "allow ${br}") hostBridgeNames;

    # the firewall reruns these on every reload without flushing FORWARD, so
    # each rule is only added when it is not there yet
    networking.firewall.extraCommands = lib.mkAfter ''
      ${lib.concatStringsSep "\n"
        (map (br: ''
          iptables -C FORWARD -i ${br} -j ACCEPT 2>/dev/null || iptables -A FORWARD -i ${br} -j ACCEPT
          iptables -C FORWARD -o ${br} -j ACCEPT 2>/dev/null || iptables -A FORWARD -o ${br} -j ACCEPT
        '') hostBridgeNames)}
    '';

    # ensure VM disk dir exists
    systemd.tmpfiles.rules = [ "d ${imageDirectory} 0755 root root - -" ];

    environment.systemPackages = [ pkgs.socat ];

    systemd.services = lib.mapAttrs (name: v: lib.mkIf v.enable (
    let
      # Determine if we're using a base image or creating a blank disk
      useBaseImage = v.baseImage != null;
      base = if useBaseImage then "${baseImageDirectory}/${v.baseImage}.qcow2" else null;
      format = "qcow2";
      uefiVars = "${imageDirectory}/${name}-ovmf-vars.fd";
      slots = helpers.pciSlots v;

      # NoCloud seed: a volume labelled cidata holding the files below. built in
      # the store, so a changed config is a new iso on the next vm start
      cloudInitFiles = lib.filterAttrs (_: text: text != null) {
        "user-data"      = v.cloudInit.userData;
        "meta-data"      = if v.cloudInit.metaData != null then v.cloudInit.metaData else ''
          instance-id: ${name}
          local-hostname: ${name}
        '';
        "network-config" = v.cloudInit.networkConfig;
      };
      cloudInitIso = pkgs.runCommand "${name}-cloud-init.iso" { nativeBuildInputs = [ pkgs.cdrkit ]; } ''
        mkdir cidata
        ${lib.concatStrings (lib.mapAttrsToList (file: text: ''
          cp ${pkgs.writeText file text} cidata/${file}
        '') cloudInitFiles)}
        genisoimage -output $out -volid cidata -joliet -rock cidata
      '';

      preScript = ''
        #!/usr/bin/env bash
        set -euo pipefail

        # 1) UEFI setup if requested and set vm image path
        ${helpers.mkUefiPreStart uefiVars v.uefi}
        vmImage='${imageDirectory}/${name}.qcow2'

        # 2) Handle disk creation based on what's specified
        if [ ! -f "$vmImage" ]; then
          mkdir -p '${imageDirectory}'
          
          ${if useBaseImage then ''
            # Create from base image
            base='${base}'
            echo "Creating VM image ${name} from base image ${v.baseImage}..."
            cp "$base" "$vmImage"

            # Grow the disk to diskSizeGB (never shrink)
            currentBytes=$(${pkgs.qemu}/bin/qemu-img info --output=json "$vmImage" | ${pkgs.jq}/bin/jq '."virtual-size"')
            targetBytes=$(( ${toString v.diskSizeGB} * 1024 * 1024 * 1024 ))
            if [ "$targetBytes" -gt "$currentBytes" ]; then
              echo "Resizing VM image ${name} to ${toString v.diskSizeGB}GB..."
              ${pkgs.qemu}/bin/qemu-img resize "$vmImage" ${toString v.diskSizeGB}G
            fi
          '' else ''
            # Create blank disk
            echo "Creating blank disk for VM ${name} (${toString v.diskSizeGB}GB)..."
            ${pkgs.qemu}/bin/qemu-img create -f qcow2 "$vmImage" ${toString v.diskSizeGB}G
          ''}
        else
          echo "VM image ${name} already exists, skipping creation"
        fi
      '';

      # press the guest's power button over qmp and give it stopTimeout seconds to
      # shut down. whatever is still running afterwards gets systemd's KillSignal.
      # a qemu started without a qmp socket goes straight to KillSignal.
      stopScript = ''
        [ -n "''${MAINPID:-}" ] || exit 0
        [ -S '${qmpSocket name}' ] || exit 0

        { printf '%s\n' '{"execute":"qmp_capabilities"}' '{"execute":"system_powerdown"}'; sleep 1; } \
          | socat - 'UNIX-CONNECT:${qmpSocket name}' || true
        timeout ${toString v.stopTimeout} tail --pid="$MAINPID" -f /dev/null || true
      '';
    in {
      description       = "QEMU VM: ${name}";
      wantedBy          = [ "multi-user.target" ];
      after             = [ "network.target" ]
                            ++ lib.optionals (v.pciHosts != []) [ "vfio-pci-bind.service" ]
                            ++ lib.optionals useBaseImage [ "prepare-qemu-image-${v.baseImage}.service" ];
      requires          = lib.optionals (v.pciHosts != []) [ "vfio-pci-bind.service" ]
                            ++ lib.optionals useBaseImage [ "prepare-qemu-image-${v.baseImage}.service" ];
      path              = [ pkgs.qemu pkgs.socat pkgs.iproute2 ];
      # never bounce a running vm on nixos-rebuild switch; unit changes (new qemu,
      # image, settings) take effect on the next manual restart or host reboot
      restartIfChanged  = false;

      serviceConfig = {
        Type           = "simple";
        Restart        = v.restart;
        ReadWritePaths = [ imageDirectory ];
        RuntimeDirectory = runtimeDirectory name;
        ExecStartPre   = [
          (pkgs.writeShellScript "qemu-${name}-pre.sh" preScript)
          (pkgs.writeShellScript "qemu-${name}-taps-up.sh" ''
            set -euo pipefail
            ${helpers.mkTapUp v.hostBridges name v.smp}
          '')
        ];
        ExecStart      = ''
          ${pkgs.qemu}/bin/qemu-system-x86_64 \
            ${helpers.prettyArgs (
              # pflash drives if UEFI
              helpers.mkUefiArgs uefiVars v.uefi

              # root disk: virtio vs SCSI
              ++ (if v.rootScsi then [
                   "-device" "virtio-scsi-pci,${helpers.pinned slots.scsi}"
                   "-drive"  "file=${imageDirectory}/${name}.qcow2,if=none,id=drive0,format=qcow2"
                   "-device" "scsi-hd,drive=drive0"
                 ] else [
                   "-drive"  "file=${imageDirectory}/${name}.qcow2,if=none,id=drive0,format=qcow2"
                   "-device" "virtio-blk-pci,drive=drive0,${helpers.pinned slots.disk}"
                 ])

              # core machine options
              ++ [
                   "-enable-kvm" "-machine" "q35" "-cpu" v.cpuType
                   "-m" (toString v.memory) "-smp" (toString v.smp)
                   "-device" "usb-ehci,${helpers.pinned slots.ehci}" "-device" "usb-tablet"
                   "-display" "vnc=:${toString v.vncPort}"
                   "-serial" "unix:${consoleSocket name},server=on,wait=off"
                   "-qmp" "unix:${qmpSocket name},server=on,wait=off"
                   "-boot" "order=${v.bootOrder}"
                 ]
              
              # installer ISO mounting
              ++ lib.optionals (v.installerIso != null) [
                   "-drive" "file=${v.installerIso},if=ide,index=0,media=cdrom,readonly=on"
                 ]
              
              # cloud-init ISO mounting
              ++ lib.optionals v.cloudInit.enable [
                   "-drive" "file=${cloudInitIso},if=ide,index=1,media=cdrom,readonly=on"
                 ]

              # bridges, PCI & USB passthrough, extra args
              ++ helpers.mkTapArgs            v.hostBridges cfg.hostName name v.smp slots
              ++ helpers.mkPciPassthroughArgs v.pciHosts slots
              ++ helpers.mkUsbPassthroughArgs v.usbHosts slots
              ++ helpers.mkExtraArgs          v.extraArgs
            )}
        '';
        ExecStop       = pkgs.writeShellScript "qemu-${name}-stop.sh" stopScript;
        ExecStopPost   = pkgs.writeShellScript "qemu-${name}-taps-down.sh" (helpers.mkTapDown v.hostBridges name);
        # qemu quits cleanly on SIGTERM, without involving the guest
        KillSignal     = "SIGTERM";
        TimeoutStopSec = v.stopTimeout + 30;
        KillMode       = "mixed";
      };
    }
    )) cfg.services
    # Add the VFIO binding service
    // lib.optionalAttrs (pciAddresses != []) {
      vfio-pci-bind = {
        description = "Bind specific PCI devices to VFIO";
        wantedBy = [ "multi-user.target" ];
        before = [ "multi-user.target" ];
        # a restart stops every vm that requires this unit; a changed device list
        # applies on the next reboot or manual restart
        restartIfChanged = false;
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = pkgs.writeShellScript "vfio-pci-bind" ''
            # Enable VFIO modules
            ${pkgs.kmod}/bin/modprobe vfio-pci
            
            ${lib.concatStringsSep "\n" (map (addr: ''
              # Bind ${addr} to VFIO
              echo "0000:${addr}" > /sys/bus/pci/devices/0000:${addr}/driver/unbind 2>/dev/null || true
              echo "vfio-pci" > /sys/bus/pci/devices/0000:${addr}/driver_override
              echo "0000:${addr}" > /sys/bus/pci/drivers/vfio-pci/bind
            '') pciAddresses)}
          '';
          ExecStop = pkgs.writeShellScript "vfio-pci-unbind" ''
            ${lib.concatStringsSep "\n" (map (addr: ''
              # Unbind ${addr} from VFIO
              echo "0000:${addr}" > /sys/bus/pci/drivers/vfio-pci/unbind 2>/dev/null || true
              echo > /sys/bus/pci/devices/0000:${addr}/driver_override
            '') pciAddresses)}
          '';
        };
      };
    };

    # console aliases
    environment.shellAliases = lib.mapAttrs' (n: _: {
      name  = "console-${n}";
      value = "sudo socat UNIX-CONNECT:${consoleSocket n} stdio";
    }) cfg.services;
  };
}