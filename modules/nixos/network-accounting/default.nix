{ config, lib, pkgs, ... }:
{
  imports = [ ./options.nix ];
  config = lib.mkIf config.mine.network-accounting.enable (import ./config.nix { inherit config pkgs; });
}
