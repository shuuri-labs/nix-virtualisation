{ config, lib, pkgs, ... }:

let
  cfg = config.virtualisation;
in
{
  options.virtualisation = {
    base.enable = lib.mkEnableOption "virtualisation";
  };

  config = lib.mkIf cfg.base.enable {
    environment.systemPackages = with pkgs; [
      qemu
      socat
    ];

    boot.kernelModules = [ "tun" "vhost_net" ];
  };
}
