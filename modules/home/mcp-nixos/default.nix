{ lib, config, userConfig, isNixOS ? true, ... }:

let
  cfg = config.mine.home.mcp-nixos;
  wrapHome = import ../../lib/mkPortableHomeConfig.nix { inherit isNixOS userConfig; };
in
{
  imports = [ ./options.nix ];

  config = lib.mkIf cfg.enable (wrapHome {
    home.packages = [ cfg.package ];

    programs.mcp = {
      enable = true;
      servers.nixos = {
        command = lib.getExe cfg.package;
        enabled = true;
      };
    };

    # Home Manager's MCP transform drops protocol.
    programs.opencode.settings.mcp.nixos = {
      type = "local";
      command = [ (lib.getExe cfg.package) ];
      enabled = true;
      protocol = "2026-07-28";
    };
  });
}
