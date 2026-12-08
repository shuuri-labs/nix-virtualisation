# QEMU VM Manager

This module provides declarative QEMU VM management with support for base images, blank disk installation, and cloud-init.

## Features

- **Base Image VMs**: Use pre-built base images (converted and cached)
- **Blank Disk VMs**: Create VMs from scratch with installer ISOs
- **Cloud-init Support**: Automatic VM configuration for Linux VMs
- **ISO Mounting**: Mount installer and cloud-init ISOs automatically

## Configuration Examples

### 1. Base Image VM (Traditional)
```nix
virtualisation.qemu.manager = {
  images."ubuntu-22.04" = {
    enable = true;
    source = "https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img";
    sourceSha256 = "...";
    sourceFormat = "qcow2";
  };

  services."ubuntu-server" = {
    enable = true;
    baseImage = "ubuntu-22.04";  # References the image above
    memory = 2048;
    diskSizeGB = 20;
    vncPort = 1;
    hostBridges = [ "br0" ];
  };
};
```

### 2. Blank Disk VM with Installer ISO
```nix
virtualisation.qemu.manager.services."windows-11" = {
  enable = true;
  baseImage = null;                                    # No base image
  diskSizeGB = 80;                                    # 80GB blank disk
  installerIso = "/path/to/windows-11.iso";          # Mount installer
  bootOrder = "dc";                                  # CD-ROM first, then disk
  memory = 4096;
  smp = 4;
  vncPort = 2;
  uefi = true;                                       # Windows needs UEFI
};
```

### 3. Cloud-init Linux VM
```nix
virtualisation.qemu.manager.services."ubuntu-cloudinit" = {
  enable = true;
  baseImage = null;                          # Blank disk
  diskSizeGB = 20;
  installerIso = "/path/to/ubuntu-22.04.iso";
  memory = 2048;
  vncPort = 3;
  
  cloudInit = {
    enable = true;
    userData = ''
      #cloud-config
      users:
        - name: admin
          sudo: ALL=(ALL) NOPASSWD:ALL
          ssh_authorized_keys:
            - ssh-rsa AAAAB3NzaC1yc2E... your-key-here
      packages:
        - htop
        - curl
      runcmd:
        - systemctl enable ssh
    '';
    metaData = ''
      instance-id: ubuntu-cloudinit-001
      local-hostname: ubuntu-cloudinit
    '';
    networkConfig = ''
      version: 2
      ethernets:
        enp1s0:
          dhcp4: true
    '';
  };
};
```

### 4. Ubuntu Server with Cloud-init (Using Base Image)
```nix
virtualisation.qemu.manager = {
  images."ubuntu-cloud" = {
    enable = true;
    source = "https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img";
    sourceSha256 = "...";
    sourceFormat = "qcow2";
  };

  services."ubuntu-cloud-server" = {
    enable = true;
    baseImage = "ubuntu-cloud";
    diskSizeGB = 20;
    memory = 2048;
    vncPort = 4;
    
    cloudInit = {
      enable = true;
      userData = ''
        #cloud-config
        users:
          - name: ubuntu
            sudo: ALL=(ALL) NOPASSWD:ALL
            ssh_authorized_keys:
              - ssh-rsa AAAAB3NzaC1yc2E... your-key-here
        package_update: true
        package_upgrade: true
        packages:
          - docker.io
          - nginx
      '';
    };
  };
};
```

## Directory Structure

- **Base images**: `/var/lib/vm/images/base/` (e.g., `ubuntu-22.04.qcow2`) — set with `baseImageDirectory`
- **VM disks**: `/var/lib/vm/images/` (e.g., `ubuntu-server.qcow2`) — set with `imageDirectory`
- **UEFI variables**: `/var/lib/vm/images/` (e.g., `ubuntu-server-ovmf-vars.fd`), created once and kept
- **Cloud-init ISOs**: built in the Nix store, nothing to manage on disk

VM disks are standalone copies (no qcow2 backing files). A VM with `baseImage` set gets a full copy of the base image, grown to `diskSizeGB`; a VM with `baseImage = null` gets a blank disk of `diskSizeGB`. Existing disks are never recreated or shrunk.

## PCI Slots

Each PCI device the module adds (disk or SCSI controller, USB controllers, NICs, passed-through devices) is pinned to a fixed slot, numbered from `0x02` in a set order; see "PCI slots" in the top-level README. Give a PCI device in `extraArgs` its own `bus=pcie.0,addr=` after those slots.

## Boot Order Options

`bootOrder` is passed to QEMU as `-boot order=`, where `c` is the first disk and `d` the first CD-ROM:

- `"cd"`: disk first, then CD-ROM (the default; a blank disk falls through to the installer)
- `"dc"`: CD-ROM first, then disk
- `"c"`: disk only
- `"d"`: CD-ROM only

## Cloud-init File Types

- **user-data**: Main configuration (users, packages, commands)
- **meta-data**: Instance metadata (hostname, instance-id); defaults to the VM name for both
- **network-config**: Network configuration (static IP, etc.)

The seed ISO is rebuilt whenever these options change and attached on the next VM start. It lives in the world-readable Nix store, so keep secrets out of it. cloud-init applies user-data once per `instance-id`: change it in `metaData` to make a provisioned guest apply a new config.

## Workflow

### For Windows/Other OS Installation:
1. Set `baseImage = null` and provide `installerIso`
2. Leave `bootOrder` at its default; the blank disk is not bootable, so the VM falls through to the ISO
3. Install OS via VNC
4. After installation, remove `installerIso`
5. Rebuild and restart the VM unit to boot from disk

### For Linux with Cloud-init:
1. Use cloud images with `baseImage` OR blank disk with installer ISO
2. Configure `cloudInit` section with your preferences
3. VM will auto-configure on first boot

## Management Commands

```bash
# Each VM is a systemd unit named after the VM
sudo systemctl start vm-name
sudo systemctl stop vm-name

# Serial console (alias for socat on /run/qemu-vm/vm-name/console.sock)
console-vm-name

# Stop gracefully: presses the guest's power button, waits up to stopTimeout seconds
sudo systemctl stop vm-name

# View logs
journalctl -u vm-name -f
```

## TODO: 
- run as own user instead of root
- cleanup, option descriptions and examples
