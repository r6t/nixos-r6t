{ lib, ... }:

{
  options.mine.exit-node-routing = {
    enable = lib.mkEnableOption "systemwide wireguard tunnel for exit node routing";

    wgConfigFile = lib.mkOption {
      type = lib.types.path;
      default = "/etc/wireguard/wg0.conf";
      description = "WireGuard configuration file path";
    };

    enableTailscale = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable Tailscale exit node routing through the WireGuard tunnel";
    };

    tailscaleEphemeral = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enroll Tailscale with ephemeral in-memory state. Disable for durable identities that survive container relaunches; requires a writable /var/lib/tailscale state mount and user.tailscale.persistent=true on the instance.";
    };

    lanCidr = lib.mkOption {
      type = lib.types.str;
      example = "10.0.0.0/24";
      description = "LAN CIDR allowed to route through the exit node. Set explicitly to avoid permitting an unintended source range.";
    };

    lanInterface = lib.mkOption {
      type = lib.types.str;
      default = "eth0";
      description = "LAN-facing interface.";
    };

    wgInterface = lib.mkOption {
      type = lib.types.str;
      default = "wg0";
      description = "WireGuard interface used for upstream egress.";
    };

    defaultGatewayAddress = lib.mkOption {
      type = lib.types.str;
      example = "10.0.0.1";
      description = "Default gateway address on the LAN. Set explicitly with lanCidr for the actual attached network.";
    };

    tailscaleInterface = lib.mkOption {
      type = lib.types.str;
      default = "tailscale0";
      description = "Tailscale interface name.";
    };

    wireguardTransportMark = lib.mkOption {
      type = lib.types.ints.between 1 4294967295;
      default = 51820;
      description = "Expected wg-quick full-tunnel fwmark permitted for encrypted underlay transport. A mismatched mark fails closed.";
    };

    tailnetIpv4Cidr = lib.mkOption {
      type = lib.types.str;
      default = "100.64.0.0/10";
      description = "Tailscale IPv4 CGNAT route to pin on the Tailscale interface.";
    };

    tailnetIpv6Cidr = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional Tailscale IPv6 route to pin on the Tailscale interface.";
    };

    tunneledDns = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "100.64.0.19" ];
      description = ''
        Addresses that must stay inside the WireGuard tunnel, such as
        in-tunnel DNS servers that overlap the tailnet CGNAT range.
        Each address gets a main-table host route through the tunnel so
        Tailscale's pinned CGNAT route can never capture it.
      '';
    };
  };
}
