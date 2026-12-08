{ config, lib, pkgs, ... }:

let
  cfg = config.virtualisation;
in
{
  imports = [
    ./base.nix
    ./bare-metal.nix
    ./intel.nix
    ./qemu
  ];

  config = {
    virtualisation.base.enable = lib.mkDefault (cfg.bareMetal.enable || cfg.intel.enable);
    virtualisation.bareMetal.enable = lib.mkDefault cfg.intel.enable;
  };
}


