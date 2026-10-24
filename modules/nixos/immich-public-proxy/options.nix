{ lib, pkgs, ... }:

let
  inherit (lib) mkEnableOption mkOption types;
  peerName = types.strMatching "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?";
in
{
  options.mine.immich-public-proxy = {
    enable = mkEnableOption "an authenticated, native Immich Public Proxy Funnel origin";
    package = mkOption {
      type = types.package;
      default = pkgs.callPackage ../../../pkgs/immich-public-proxy/package.nix { };
      description = "Pinned IPP v4 package, with loopback binding and redacted logs.";
    };
    publicUrl = mkOption { type = types.strMatching "https://[a-zA-Z0-9.-]+"; };
    originSecretFile = mkOption {
      type = types.str;
      description = "Runtime file containing one or two lowercase 64-hex origin tokens, one per line. Never a Nix store path.";
    };
    backendPeer = mkOption { type = peerName; default = "immich"; };
    backendPort = mkOption { type = types.port; default = 2284; };
    port = mkOption { type = types.port; default = 3000; };
    gatewayPort = mkOption { type = types.port; default = 8080; };
    settings = mkOption {
      type = types.attrs;
      default = { };
      description = "Upstream JSON configuration merged over privacy-oriented defaults.";
    };
    funnelEnableFile = mkOption {
      type = types.str;
      default = "/etc/immich-public-proxy/enable-funnel";
      description = "Runtime marker required to start public Funnel ingress. Removing it and stopping ipp-funnel disables ingress.";
    };
    backend = {
      enable = mkEnableOption "a private, share-only Immich API listener for the IPP peer";
      port = mkOption { type = types.port; default = 2284; };
      immichPort = mkOption { type = types.port; default = 2283; };
      allowedPeer = mkOption { type = peerName; default = "immich-public-proxy"; };
      allowedTag = mkOption {
        type = types.strMatching "tag:[a-zA-Z0-9-]+";
        default = "tag:immich-public-proxy";
      };
    };
  };
}
