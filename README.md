# nix-virtualisation

A declarative NixOS module for managing QEMU virtual machines. Define your entire VM infrastructure as code with support for base images, cloud-init provisioning, and hardware passthrough.

## Features

- **Declarative VM Management** - Define VMs entirely in Nix configuration with automatic systemd service generation
- **Base Image Support** - Automatically download, cache, and convert cloud images (Ubuntu, etc.)
- **Blank Disk VMs** - Create VMs from scratch with installer ISOs for Windows or other operating systems
- **Cloud-init Integration** - Automatic Linux VM provisioning with user-data, metadata, and network configuration
- **Hardware Passthrough** - PCI device passthrough with automatic VFIO binding and USB device passthrough
- **Network Management** - Host bridge support, automatic TAP interface creation, and MAC address generation
- **No libvirt** - Each VM is a plain QEMU process in a systemd unit
- **UEFI Support** - OVMF firmware for Windows and modern OS installations
- **VNC and Serial Console** - Every VM gets a VNC display and a serial console socket

## Installation

Add the flake to your NixOS configuration:

```nix
{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nix-virtualisation.url = "github:shuuri-labs/nix-virtualisation/version-2";
  };

  outputs = { self, nixpkgs, nix-virtualisation, ... }: {
    nixosConfigurations.your-host = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        nix-virtualisation.nixosModules.default
        ./configuration.nix
      ];
    };
  };
}
```

## Quick Start

### Enable Base Virtualization

Pick the highest level you need; each one turns on the ones above it.

```nix
{
  # QEMU and the kernel modules it needs; turned on automatically once a VM is defined
  virtualisation.base.enable = true;

  # base + IOMMU/VFIO for hardware passthrough
  virtualisation.bareMetal.enable = true;

  # bareMetal + Intel-specific KVM and IOMMU settings
  virtualisation.intel.enable = true;
}
```

### Create a VM with a Cloud Image

```nix
virtualisation.qemu.manager = {
  images."ubuntu-22.04" = {
    enable = true;
    source = "https://cloud-images.ubuntu.com/jammy/current/jammy-server-cloudimg-amd64.img";
    sourceSha256 = "sha256-...";
    sourceFormat = "qcow2";
  };

  services."ubuntu-server" = {
    enable = true;
    baseImage = "ubuntu-22.04";
    diskSizeGB = 20;  # base image copy is grown to this size
    memory = 2048;
    smp = 2;
    vncPort = 1;
    hostBridges = [ "br0" ];

    cloudInit = {
      enable = true;
      userData = ''
        #cloud-config
        users:
          - name: admin
            sudo: ALL=(ALL) NOPASSWD:ALL
            ssh_authorized_keys:
              - ssh-rsa AAAAB3... your-key
        packages:
          - htop
          - curl
      '';
    };
  };
};
```

### Create a Windows VM

```nix
virtualisation.qemu.manager.services."windows-11" = {
  enable = true;
  baseImage = null;                        # No base image (blank disk)
  diskSizeGB = 80;
  installerIso = "/path/to/windows-11.iso";
  bootOrder = "dc";                        # CD-ROM first, then disk
  memory = 8192;
  smp = 4;
  vncPort = 2;
  uefi = true;                             # Windows requires UEFI
};
```

### Hardware Passthrough

```nix
virtualisation.qemu.manager.services."gaming-vm" = {
  enable = true;
  baseImage = "windows-base";
  memory = 16384;
  smp = 8;
  vncPort = 3;
  uefi = true;

  # PCI passthrough (e.g., GPU)
  # addresses as `lspci` prints them, without the 0000: domain
  pciHosts = [
    { address = "01:00.0"; }  # GPU
    { address = "01:00.1"; }  # GPU Audio
  ];

  # USB passthrough
  usbHosts = [
    { vendorId = "0x046d"; productId = "0xc52b"; }  # Logitech receiver
  ];
};
```

## Configuration Options

### Global Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `virtualisation.base.enable` | bool | on when a VM is defined, or `bareMetal` or `intel` is on | QEMU packages and kernel modules |
| `virtualisation.bareMetal.enable` | bool | on when `intel` is | Enable IOMMU/VFIO for device passthrough |
| `virtualisation.intel.enable` | bool | `false` | Enable Intel-specific KVM features |
| `virtualisation.qemu.manager.imageDirectory` | string | `/var/lib/vm/images` | Directory for VM disk images |
| `virtualisation.qemu.manager.baseImageDirectory` | string | `/var/lib/vm/images/base` | Directory for cached base images |
| `virtualisation.qemu.manager.hostName` | string | `networking.hostName` | Seed for the generated MAC addresses |

### Image Options

| Option | Type | Description |
|--------|------|-------------|
| `enable` | bool | Enable this base image |
| `source` | string/package | URL to download the image from, or a package that already is the image |
| `sourceSha256` | string/null | Hash of the download; required when `source` is a URL |
| `sourceFormat` | enum | Source format: `raw` (default), `vmdk`, `vdi`, `vhdx`, `qcow`, `qcow2` |
| `compressedFormat` | enum/null | Archive type, if any: `zip`, `gz`, `bz2`, `xz` |

### Service (VM) Options

| Option | Type | Default | Description |
|--------|------|---------|-------------|
| `enable` | bool | `false` | Enable this VM |
| `baseImage` | string/null | `null` | Name of base image to use (null for blank disk) |
| `diskSizeGB` | int | `20` | Disk size in GB (blank disks created at this size; base-image copies grown to it, never shrunk) |
| `memory` | int | `512` | RAM in MB |
| `smp` | int | `2` | Number of CPU cores |
| `cpuType` | string | `"host"` | QEMU `-cpu` model |
| `vncPort` | int | required | VNC display number, unique per host (TCP port `5900 + vncPort`) |
| `uefi` | bool | `false` | Enable UEFI boot |
| `rootScsi` | bool | `false` | Attach the root disk through virtio-scsi instead of virtio-blk |
| `bootOrder` | string | `"cd"` | QEMU boot order letters: `c` disk, `d` CD-ROM |
| `installerIso` | string/null | `null` | Path to installer ISO |
| `hostBridges` | list | `[]` | Host bridges; the VM gets one virtio NIC per entry, in order, each at a fixed PCI slot (see [PCI slots](#pci-slots)) with one queue per vCPU (see [Networking](#networking)) |
| `pciHosts` | list | `[]` | PCI devices to pass through (`{ address = "01:00.0"; }`) |
| `usbHosts` | list | `[]` | USB devices to pass through (`{ vendorId; productId; }`) |
| `extraArgs` | list | `[]` | Extra QEMU arguments, each without its leading dash |
| `restart` | enum | `"always"` | systemd `Restart=` policy of the VM unit |
| `stopTimeout` | int | `90` | Seconds the guest gets to shut down when the unit stops |
| `cloudInit` | submodule | - | Cloud-init configuration |

### Cloud-init Options

| Option | Type | Description |
|--------|------|-------------|
| `enable` | bool | Build a NoCloud seed ISO and attach it as a CD-ROM |
| `userData` | string/null | Contents of `user-data` |
| `metaData` | string/null | Contents of `meta-data`; defaults to `instance-id` and `local-hostname` set to the VM name |
| `networkConfig` | string/null | Contents of `network-config` (Netplan v2 format) |

The ISO is built in the Nix store, so it is rebuilt whenever these options change and attached on the next VM start. Two consequences:

- The store is world-readable: do not put secrets in these options.
- cloud-init applies user-data once per `instance-id`. To make an already-provisioned guest apply a changed config, change `instance-id` in `metaData` as well.

## Directory Structure

```
/var/lib/vm/
├── images/
│   ├── base/                    # Cached base images
│   │   └── ubuntu-22.04.qcow2
│   ├── ubuntu-server.qcow2      # VM disk images
│   └── ubuntu-server-ovmf-vars.fd  # UEFI variables, for VMs with uefi = true
```

## Management Commands

```bash
# Each VM is a systemd unit named after the VM
sudo systemctl start ubuntu-server
sudo systemctl stop ubuntu-server

# View VM status
sudo systemctl status ubuntu-server

# Access VM console (via serial)
console-ubuntu-server    # Auto-generated alias

# View VM logs
journalctl -u ubuntu-server -f

# Connect via VNC
vncviewer localhost:5901  # Port = 5900 + vncPort
```

### UEFI variables

A VM with `uefi = true` keeps its firmware variables (boot entries, boot order) in `<imageDirectory>/<name>-ovmf-vars.fd`. The file is created from a blank template on first start and kept from then on. If a VM stops booting after a firmware update, stop it and delete the file; it is recreated blank on the next start.

### Shutdown

Stopping a VM unit (including at host shutdown) presses the guest's ACPI power button through QEMU's QMP socket and waits up to `stopTimeout` seconds for the guest to power off. A guest that is still running after that is cut off: QEMU is told to quit. A clean shutdown therefore needs a guest that reacts to the power button.

### Sockets

Each running VM has a directory `/run/qemu-vm/<name>/` holding `console.sock` (serial console, what the `console-<name>` alias connects to) and `qmp.sock` (QEMU machine protocol).

Because the unit carries the VM's name, do not give a VM the name of another systemd service on the host.

VNC has no password and the module does not open its port in the firewall. Reach it from the host itself or through an SSH tunnel, or open the port yourself on a network you trust.

### Networking

Each `hostBridges` entry gives the VM a virtio NIC backed by a host tap device named after the VM: its first 12 characters, a dash and the NIC's index (`ubuntu-serve-0`). The unit creates the tap, attaches it to the bridge with the bridge's MTU and brings it up before QEMU starts, and deletes it after QEMU stops. Evaluation fails if two taps would get the same name or a tap would take a bridge's name.

The tap has one queue per vCPU (`smp`), served by vhost-net, and the NIC offers the guest as many queue pairs, so the guest can spread network processing over all its vCPUs. A Linux guest uses them all without configuration; check with `ls /sys/class/net/<nic>/queues/` in the guest. A single connection still stays on one queue: the spread shows with several at once.

The module opens the host firewall's `FORWARD` chain for traffic in and out of every bridge a VM uses.

### PCI slots

Every PCI device the module adds sits at a fixed slot on the q35 root bus (`pcie.0`), so the guest sees the same hardware layout however the module builds the QEMU command line. Slots are numbered from `0x02`, in this order:

1. virtio-scsi controller, if `rootScsi`
2. USB EHCI controller
3. one virtio NIC per `hostBridges` entry, in list order
4. one device per `pciHosts` entry, in list order
5. USB xHCI controller, if `usbHosts` is not empty
6. virtio root disk, unless `rootScsi`

Appending to `hostBridges` or `pciHosts` moves every device later in this list up one slot; a guest that names its interfaces by slot (for example `enp4s0`) sees those names change. A PCI device added through `extraArgs` should carry its own `bus=pcie.0,addr=` on a slot after the module's, or it can take a slot the module assigns and QEMU will not start.

## Applying Changes

`nixos-rebuild switch` never restarts a running VM, nor the helper units a VM depends on (`vfio-pci-bind`, `prepare-qemu-image-<name>`). Changed VM settings, including the list of passed-through PCI devices, take effect the next time the VM unit is restarted by hand or the host reboots.

## Module Structure

```
nix-virtualisation/
├── flake.nix              # Flake configuration
├── default.nix            # Main module entry point
├── base.nix               # Base virtualization setup
├── bare-metal.nix         # IOMMU/VFIO configuration
├── intel.nix              # Intel KVM settings
└── qemu/
    ├── default.nix        # QEMU module aggregator
    ├── options.nix        # Configuration options
    ├── lib.nix            # Type definitions (exported)
    ├── README.md          # Detailed usage examples
    ├── image-manager/     # Image download/conversion
    └── service-manager/   # VM service generation
```

## Using the Type Library

The module exports type definitions for external use:

```nix
{
  inputs.nix-virtualisation.url = "github:shuuri-labs/nix-virtualisation/version-2";
}

# Access types via:
# nix-virtualisation.lib.types.image
# nix-virtualisation.lib.types.service
# nix-virtualisation.lib.types.cloudInit
# nix-virtualisation.lib.types.pciHost
# nix-virtualisation.lib.types.usbHost
```

## Requirements

- NixOS (tested on nixos-unstable)
- Intel or AMD CPU with virtualization support (VT-x/AMD-V)
- For passthrough: IOMMU support (VT-d/AMD-Vi)

## License

MIT

## Contributing

Contributions are welcome! Please feel free to submit issues and pull requests.
