{ lib, pkgs, ... }:

{
  options.mine.home.mcp-nixos = {
    enable = lib.mkEnableOption "mcp-nixos for shared MCP clients";

    package = lib.mkPackageOption pkgs "mcp-nixos" { };
  };
}
