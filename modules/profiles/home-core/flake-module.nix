{ inputs, ... }:

{
  flake.modules.nixos.home-core = { lib, pkgs, ... }: {
    imports = [
      inputs.home-manager.nixosModules.home-manager
      ../../home/atuin/options.nix
      ../../home/atuin/config.nix
      ../../home/fish/options.nix
      ../../home/fish/config.nix
      ../../home/git/options.nix
      ../../home/git/config.nix
      ../../home/home-manager/options.nix
      ../../home/home-manager/config.nix
      ../../home/mcp-nixos/default.nix
      ../../home/nixvim/default.nix
    ];

    mine.home = {
      mcp-nixos = {
        enable = lib.mkDefault true;
        package = lib.mkDefault
          inputs.mcp-nixos.packages.${pkgs.stdenv.hostPlatform.system}.mcp-nixos;
      };
      nixvim.enable = lib.mkDefault true;
    };
  };
}
