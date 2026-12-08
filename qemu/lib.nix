{ lib }:

let
  # Define basic types first
  image = lib.types.submodule {
    options = {
      enable = lib.mkEnableOption "Build and convert this QEMU image";

      source = lib.mkOption {
        type        = lib.types.nullOr (lib.types.either lib.types.str lib.types.package);
        default     = null;
        description = ''
          URL to fetch the image from (needs `sourceSha256`), or a package or
          store path that already is the image.
        '';
      };

      sourceSha256 = lib.mkOption {
        type        = lib.types.nullOr lib.types.str;
        default     = null;
        description = ''
          Hash of the download; required when `source` is a URL.
          Get it with `nix-prefetch-url <url>`.
        '';
      };

      sourceFormat = lib.mkOption {
        type        = lib.types.enum [ "raw" "vmdk" "vdi" "vhdx" "qcow" "qcow2" ];
        default     = "raw";
        description = "Format of the source image.";
      };

      compressedFormat = lib.mkOption {
        type        = lib.types.nullOr (lib.types.enum [ "zip" "gz" "bz2" "xz" ]);
        default     = null;
        description = "Decompression type, if the source is an archive.";
      };
    };
  };

  usbHost = lib.types.submodule {
    options = {
      vendorId  = lib.mkOption { type = lib.types.str; };
      productId = lib.mkOption { type = lib.types.str; };
    };
  };

  pciHost = lib.types.submodule {
      options = {
        address = lib.mkOption { type = lib.types.str; };
    };
  };

  cloudInit = lib.types.submodule {
    options = {
      enable = lib.mkEnableOption "a cloud-init NoCloud seed ISO, attached as a CD-ROM. Its contents are world-readable in the Nix store";
      
      userData = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Contents of the user-data file.";
      };
      
      metaData = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Contents of the meta-data file. Defaults to an instance-id and local-hostname equal to the VM name.";
      };
      
      networkConfig = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Contents of the network-config file.";
      };
    };
  };

  # Define service type that references the above types
  service = lib.types.submodule {
    options = {
      enable       = lib.mkEnableOption "QEMU virtual machine";
      baseImage    = lib.mkOption { 
        type = lib.types.nullOr lib.types.str; 
        default = null;
        description = "Base image to use. If null, creates a blank disk.";
      };
      rootScsi     = lib.mkOption { type = lib.types.bool; default = false; };
      uefi         = lib.mkOption { type = lib.types.bool; default = false; };
      cpuType      = lib.mkOption { type = lib.types.str;  default = "host"; };
      memory       = lib.mkOption { type = lib.types.ints.positive; default = 512; };
      smp          = lib.mkOption { type = lib.types.ints.positive; default = 2; };
      hostBridges  = lib.mkOption { type = lib.types.listOf lib.types.str; default = []; };
      pciHosts     = lib.mkOption { type = lib.types.listOf pciHost; default = []; };
      usbHosts     = lib.mkOption { type = lib.types.listOf usbHost; default = []; };
      vncPort      = lib.mkOption { type = lib.types.ints.between 0 99; };
      extraArgs    = lib.mkOption { type = lib.types.listOf lib.types.str; default = []; };
      restart      = lib.mkOption {
        type = lib.types.enum [ "no" "on-success" "on-failure" "on-abnormal" "on-watchdog" "on-abort" "always" ];
        default = "always";
        description = "systemd Restart= policy of the VM unit.";
      };
      
      stopTimeout  = lib.mkOption {
        type = lib.types.ints.positive;
        default = 90;
        description = "Seconds the guest gets to shut down after its power button is pressed when the VM unit stops. After that QEMU is told to quit.";
      };

      # Disk configuration
      diskSizeGB   = lib.mkOption { 
        type = lib.types.ints.positive; 
        default = 20;
        description = "Size of the VM disk in GB. Blank disks are created at this size; disks copied from a base image are grown to it (never shrunk).";
      };
      
      # Installation support
      installerIso = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Path to installer ISO to mount as CD-ROM.";
      };
      
      bootOrder = lib.mkOption {
        type = lib.types.str;
        default = "cd";
        description = "QEMU -boot order letters: 'c' is the first disk, 'd' the first CD-ROM. 'cd' tries the disk first, 'dc' the CD-ROM first.";
      };
      
      # Cloud-init support  
      cloudInit = lib.mkOption {
        type = cloudInit;
        default = {};
      };
    };
  };
in
{
  types = {
    inherit image usbHost pciHost cloudInit service;
  };
} 