{ lib, ... }:
{
  options.mine.network-accounting = {
    enable = lib.mkEnableOption "persistent passive LAN, tailnet, and routed egress accounting";
    role = lib.mkOption {
      type = lib.types.enum [ "router" "gateway" "endpoint" ];
      default = "endpoint";
      description = "Router counts direct WAN; gateway separates LAN and tailnet VPN egress; endpoint counts local tailnet service traffic.";
    };
    lanInterface = lib.mkOption { type = lib.types.str; default = "lan0"; };
    uplinkInterface = lib.mkOption { type = lib.types.str; default = "wan0"; };
    tailnetInterface = lib.mkOption { type = lib.types.str; default = "tailscale0"; };
    lanCidr = lib.mkOption { type = lib.types.str; default = "10.0.0.0/24"; };
    interval = lib.mkOption { type = lib.types.ints.between 5 300; default = 15; };
    maxKeys = lib.mkOption { type = lib.types.ints.between 16 16384; default = 4096; };
    maxClients = lib.mkOption { type = lib.types.ints.between 16 4096; default = 1024; };
    historyDays = lib.mkOption { type = lib.types.ints.between 32 730; default = 180; };
    exportDays = lib.mkOption { type = lib.types.ints.between 32 365; default = 90; };
    collectDns = lib.mkOption { type = lib.types.bool; default = false; };
    knownClients = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          name = lib.mkOption { type = lib.types.str; };
          notes = lib.mkOption { type = lib.types.str; default = ""; };
          kind = lib.mkOption { type = lib.types.str; default = "annotated_device"; };
        };
      });
      default = { };
      description = "Private annotations keyed by exact MAC or stable Tailscale node ID. Annotation does not grant network trust.";
    };
    addressAnnotations = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Expected names at declaratively assigned addresses. Shown explicitly as configured-address evidence, never used as traffic-series identity.";
    };
  };
}
