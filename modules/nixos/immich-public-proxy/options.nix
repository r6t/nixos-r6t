{ lib, pkgs, ... }:

let
  inherit (lib) mkEnableOption mkOption types;
  peerName = types.strMatching "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?";
  address = types.strMatching "[0-9A-Fa-f:.]+";
in
{
  options.mine.immich-public-proxy = {
    enable = mkEnableOption "an authenticated, native Immich Public Proxy origin";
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
    immichUrl = mkOption {
      type = types.strMatching "https?://[^[:space:]]+";
      description = "Private Immich share-API URL; its port must match backendPort.";
    };
    backendPort = mkOption { type = types.port; default = 2284; };
    networkInterface = mkOption {
      type = types.nullOr (types.strMatching "[a-zA-Z0-9_.-]{1,15}");
      default = null;
      description = "Trusted overlay or loopback interface for private peer traffic; supplied by the selected adapter.";
    };
    backendAddresses = mkOption {
      type = types.listOf address;
      default = [ ];
      description = "Static backend IPs. Empty denies access until a network adapter fills the peer sets.";
    };
    port = mkOption { type = types.port; default = 3000; };
    gatewayPort = mkOption { type = types.port; default = 8080; };
    settings = mkOption {
      type = types.attrs;
      default = { };
      description = "Upstream JSON configuration merged over privacy-oriented defaults.";
    };
    ingressEnableFile = mkOption {
      type = types.str;
      default = "/etc/immich-public-proxy/enable-public-ingress";
      description = "Runtime marker required by the loopback ingress gateway and optional publisher.";
    };
    backend = {
      enable = mkEnableOption "a private, share-only Immich API listener for the IPP peer";
      port = mkOption { type = types.port; default = 2284; };
      immichPort = mkOption { type = types.port; default = 2283; };
      allowedAddresses = mkOption {
        type = types.listOf address;
        default = [ ];
        description = "Static authorized proxy IPs; a network adapter may instead maintain the peer sets.";
      };
    };
    tailscale = {
      enable = mkEnableOption "the optional Tailscale peer-discovery and Funnel adapter";
      backendPeer = mkOption { type = peerName; default = "immich"; };
      proxyPeer = mkOption { type = peerName; default = "immich-public-proxy"; };
      proxyTag = mkOption {
        type = types.strMatching "tag:[a-zA-Z0-9-]+";
        default = "tag:immich-public-proxy";
      };
      funnel.enable = mkOption { type = types.bool; default = true; };
    };
  };
}
