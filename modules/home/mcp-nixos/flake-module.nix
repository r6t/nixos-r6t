{ inputs, ... }:

{
  flake.modules.homeManager.mcp-nixos =
    { config, lib, pkgs, ... }:
    {
      imports = [ ./default.nix ];

      config = lib.mkIf config.mine.home.mcp-nixos.enable {
        mine.home.mcp-nixos.package = lib.mkDefault
          inputs.mcp-nixos.packages.${pkgs.stdenv.hostPlatform.system}.mcp-nixos;
      };
    };
}
