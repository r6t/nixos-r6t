{ lib, config, ... }:
{
  options.mine.tailscale = {
    enable = lib.mkEnableOption "enable tailscale";

    authKeyFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Path to a file containing a Tailscale auth key.
        When set, tailscale auto-connects on boot using this key.
        Use an ephemeral + reusable key for containers that relaunch frequently.
        The file is bind-mounted into the container via the incus profile.
      '';
    };

    ephemeral = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Mark the tailscale node as ephemeral (deleted when it goes offline)";
    };

    acceptDns = lib.mkOption {
      type = lib.types.bool;
      default = !config.boot.isContainer;
      description = "Accept DNS configuration from Tailscale. Defaults to false in containers to preserve local dnsmasq pattern.";
    };

    extraUpFlags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra flags to pass to 'tailscale up'";
    };

    logoutAfterUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "dnsmasq.service" ];
      description = "Order the daemon after these units so ephemeral logout completes before their shutdown. Add the upstream tunnel unit on VPN gateways.";
    };

    egress = {
      exitNode = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Required canonical exit for guarded workloads. Null leaves this role disabled (e.g. monitoring or exit servers).";
      };
      backupExitNode = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Declared fallback exit, used only while the canonical exit is unavailable. Selection always returns to the canonical exit when it reappears.";
      };
      underlayInterface = lib.mkOption { type = lib.types.str; default = "eth0"; };
      localNetworks = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Guest-local CIDRs, such as a Docker bridge, that need connected main-table routes before the exit route. Default routes remain suppressed; the underlay guard still applies. Reserves rule priority 5100/protocol 195.";
      };
      tunneledDnsServers = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "100.64.0.19" ];
        description = ''
          DNS server addresses that must resolve through the selected exit,
          such as in-tunnel servers overlapping the tailnet CGNAT range.
          The guard reserves their main-table lookup and the reconciler pins
          host routes to the selected exit whenever the exit is replaced.
        '';
      };
      backendPorts = lib.mkOption { type = lib.types.listOf lib.types.port; default = [ ]; };
      ingressAddresses = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "Exact trusted ingress tailnet addresses allowed to backendPorts; loopback remains available for local plumbing.";
      };
      workloadUnits = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ "docker" ];
        description = "Service names requiring the persistent guard before starting. No .service suffix.";
      };
      reconcileInterval = lib.mkOption { type = lib.types.ints.between 5 300; default = 8; };
    };
  };
}
