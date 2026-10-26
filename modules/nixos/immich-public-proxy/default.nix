{ config, lib, pkgs, ... }:

let
  cfg = config.mine.immich-public-proxy;
in
{
  imports = [ ./options.nix ];
  config = lib.mkMerge [
    (lib.mkIf cfg.enable (import ./proxy.nix { inherit config lib pkgs; }))
    (lib.mkIf cfg.backend.enable (import ./backend.nix { inherit config lib pkgs; }))
    (lib.mkIf cfg.tailscale.enable (import ./tailscale.nix { inherit config lib pkgs; }))
  ];
}
