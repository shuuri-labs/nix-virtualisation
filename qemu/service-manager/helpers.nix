{ lib, pkgs }:

rec {
  # Generate a simple MAC by appending a padded number to the base MAC
  genMac = hostName: vmName: idx: let
    hostNameHash = builtins.hashString "md5" hostName;
    vmNameHash = builtins.hashString "md5" vmName;
    # Generate a simple MAC by appending a padded number to the base MAC
    secondOctet = builtins.substring 0 2 hostNameHash;
    thirdOctet = builtins.substring 2 2 hostNameHash;

    fourthOctet = builtins.substring 0 2 vmNameHash;
    fifthOctet = builtins.substring 2 2 vmNameHash;

    lastOctet = if idx < 10 then "0${builtins.toString idx}" else builtins.toString idx;
  in "02:${secondOctet}:${thirdOctet}:${fourthOctet}:${fifthOctet}:${lastOctet}";

  # q35 puts its host bridge at slot 00 and the default vga at 01, and keeps 1f
  # for its lpc/sata/smbus functions
  firstSlot = 2;
  lastSlot  = 30;

  # every pci device the module adds gets a fixed slot on pcie.0, in the order
  # qemu used to hand them out on its own: command-line order from slot 02,
  # with a virtio-blk root disk last, where qemu put it when it was attached
  # with -drive if=virtio
  pciSlots = v: let
    order = lib.optional v.rootScsi "scsi"
      ++ [ "ehci" ]
      ++ lib.genList (i: "nic${toString i}") (builtins.length v.hostBridges)
      ++ lib.genList (i: "pci${toString i}") (builtins.length v.pciHosts)
      ++ lib.optional (v.usbHosts != []) "xhci"
      ++ lib.optional (!v.rootScsi) "disk";
  in lib.listToAttrs (lib.imap0 (i: name: lib.nameValuePair name (firstSlot + i)) order);

  slotAddr = slot: "0x${lib.toLower (lib.toHexString slot)}";
  pinned   = slot: "bus=pcie.0,addr=${slotAddr slot}";

  mkTapArgs = hostBridges: hostName: vmName: smp: slots:
    builtins.concatLists (builtins.genList (idx: [
      "-netdev" "tap,id=${vmName}-net${builtins.toString idx},br=${builtins.elemAt hostBridges idx},helper=/run/wrappers/bin/qemu-bridge-helper,vhost=on"
      "-device" "virtio-net-pci,netdev=${vmName}-net${builtins.toString idx},mac=${genMac hostName vmName idx},mq=on,vectors=${builtins.toString (smp*2)},tx=bh,${pinned slots."nic${builtins.toString idx}"}"
    ]) (builtins.length hostBridges));

  mkPciPassthroughArgs = hosts: slots:
    builtins.concatLists (lib.imap0 (idx: h: [ "-device" "vfio-pci,host=${h.address},${pinned slots."pci${builtins.toString idx}"}" ]) hosts);

  mkUsbPassthroughArgs = hosts: slots:
    if builtins.length hosts > 0 then
      [ "-usb" "-device" "qemu-xhci,id=xhci,${pinned slots.xhci}" ] ++
      (builtins.map (h: "-device usb-host,bus=xhci.0,vendorid=${h.vendorId},productid=${h.productId}") hosts)
    else [];

  mkExtraArgs = extra: builtins.concatLists (builtins.map (a: [ "-${a}" ]) extra);

  mkUefiArgs = varsFile: enable: let
    code     = "${pkgs.OVMFFull.fd}/FV/OVMF_CODE.fd";
  in
    builtins.concatLists [
      (if enable then [ "-drive" "if=pflash,format=raw,readonly=on,file=${code}" ] else [])
      (if enable then [ "-drive" "if=pflash,format=raw,file=${varsFile}" ] else [])
    ];

  # the vars file is the vm's firmware nvram: seeded from the blank template
  # once, then kept
  mkUefiPreStart = varsFile: enable:
    if enable then ''
      if [ ! -f '${varsFile}' ]; then
        ${pkgs.coreutils}/bin/install -m0644 -o root -D \
          ${pkgs.OVMFFull.fd}/FV/OVMF_VARS.fd '${varsFile}'
      fi
    '' else "";

  prettyArgs = args: builtins.concatStringsSep " \\\n  " args;
}
