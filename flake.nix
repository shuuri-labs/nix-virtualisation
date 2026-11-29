{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs, ... }: {
    nixosModules.default = ./default.nix;
    
    # Export the QEMU library for external use
    lib = import ./qemu/lib.nix { lib = nixpkgs.lib; };
  };
}