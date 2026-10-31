{ lib, config, pkgs, ... }:

let
  cfg = config.mine.exit-node-routing;
  guardSettings = pkgs.writeText "vpn-exit-guard.json" (builtins.toJSON {
    mode = "gateway";
    underlayInterface = cfg.lanInterface;
    wireguardInterface = cfg.wgInterface;
    tailnetInterface = cfg.tailscaleInterface;
    wireguardMark = cfg.wireguardTransportMark;
    inherit (cfg) lanCidr;
  });
in
lib.mkMerge [
  # Base WireGuard exit node configuration
  {
    boot.kernel.sysctl = {
      "net.ipv4.ip_forward" = true;
      "net.ipv6.conf.all.forwarding" = true;

      # Modern conntrack limits for high-throughput exit nodes
      "net.netfilter.nf_conntrack_max" = 2097152;
      "net.netfilter.nf_conntrack_buckets" = 524288;

      # High-throughput buffering
      "net.core.rmem_max" = 134217728;
      "net.core.wmem_max" = 134217728;
      "net.ipv4.tcp_rmem" = "4096 87380 134217728";
      "net.ipv4.tcp_wmem" = "4096 65536 134217728";
    };

    environment.systemPackages = with pkgs; [ iperf nettools ];

    # A separate hook still sees packets ACCEPTed by ts-forward. It is installed
    # before interfaces/workloads and remains through daemon/tunnel shutdown.
    systemd.services = {
      vpn-exit-guard = {
        description = "Fail-closed LAN/tailnet to WireGuard forwarding and local egress";
        wantedBy = [ "sysinit.target" ];
        wants = [ "network-pre.target" ];
        before = [ "network-pre.target" "tailscaled.service" "wg-quick-${cfg.wgInterface}.service" ];
        after = [ "systemd-modules-load.service" ];
        unitConfig.DefaultDependencies = false;
        path = [ pkgs.nftables ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${pkgs.python3}/bin/python3 ${../tailscale/egress_guard.py} --config ${guardSettings}";
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictAddressFamilies = [ "AF_NETLINK" "AF_UNIX" ];
          RestrictSUIDSGID = true;
          MemoryMax = "128M";
          TasksMax = 16;
          TimeoutStartSec = 20;
        };
      };
      "wg-quick-${cfg.wgInterface}" = {
        requires = [ "vpn-exit-guard.service" ];
        after = [ "vpn-exit-guard.service" ];
      };

      # Restart the tunnel in place when the peer handshake goes stale, without
      # container or Tailscale identity churn. The fail-closed guard stays up.
      wg-handshake-watchdog = {
        description = "Restart the Mullvad tunnel when the peer handshake goes stale";
        path = [ pkgs.wireguard-tools pkgs.coreutils pkgs.systemd ];
        serviceConfig = {
          Type = "oneshot";
          ExecStart = pkgs.writeShellScript "wg-handshake-watchdog" ''
            set -u
            iface="${cfg.wgInterface}"
            if ! wg show "$iface" >/dev/null 2>&1; then
              exit 0
            fi
            now=$(date +%s)
            oldest=$now
            never=0
            for ts in $(wg show "$iface" latest-handshakes | cut -f2); do
              if [ "$ts" -eq 0 ]; then
                never=1
                break
              fi
              if [ "$ts" -lt "$oldest" ]; then
                oldest=$ts
              fi
            done
            if [ "$never" -eq 1 ]; then
              started=$(systemctl show "wg-quick-$iface.service" -p ExecMainStartTimestamp --value)
              started_epoch=$(date -d "$started" +%s)
              if [ $(( now - started_epoch )) -lt 240 ]; then
                exit 0
              fi
            else
              if [ $(( now - oldest )) -le 180 ]; then
                exit 0
              fi
            fi
            systemctl restart "wg-quick-$iface.service"
          '';
        };
      };

      # Tunnel-only addresses (e.g. in-tunnel DNS servers that overlap the
      # tailnet CGNAT range) must stay on wg0 in the main table, or the
      # pinned CGNAT route on the tailscale interface captures them.
      wg-tunnel-routes = lib.mkIf (cfg.tunneledDns != [ ]) {
        description = "Keep tunnel-only hosts inside the WireGuard tunnel";
        wantedBy = [ "multi-user.target" ];
        after = [ "wg-quick-${cfg.wgInterface}.service" ];
        bindsTo = [ "wg-quick-${cfg.wgInterface}.service" ];
        partOf = [ "wg-quick-${cfg.wgInterface}.service" ];
        path = [ pkgs.iproute2 ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        script = lib.concatMapStringsSep "\n"
          (
            server:
            let
              family = lib.optionalString (lib.hasInfix ":" server) "-6";
              prefix = if lib.hasInfix ":" server then "128" else "32";
            in
            "ip ${family} route replace ${lib.escapeShellArg (server + "/" + prefix)} dev ${cfg.wgInterface}"
          )
          cfg.tunneledDns;
      };
    };

    systemd.timers.wg-handshake-watchdog = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "2min";
        OnUnitActiveSec = "60s";
        AccuracySec = "5s";
      };
    };

    networking = {
      defaultGateway = {
        address = cfg.defaultGatewayAddress;
        interface = cfg.lanInterface;
      };
      nameservers = [ "127.0.0.1" ];

      interfaces.${cfg.lanInterface}.useDHCP = false;

      wg-quick.interfaces.${cfg.wgInterface} = {
        configFile = cfg.wgConfigFile;
        autostart = true;
      };

      nftables.enable = false;

      firewall = {
        enable = true;
        checkReversePath = "loose";
        allowPing = true;
        # Default-deny forwarding keeps this acting only as an explicit
        # LAN/tailnet -> Mullvad router, with a kill-switch if wg0 is down.
        extraCommands = ''
          iptables -D FORWARD -o ${cfg.lanInterface} ! -d ${cfg.lanCidr} -m comment --comment exit-node-killswitch -j DROP 2>/dev/null || true
          iptables -D FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -m comment --comment exit-node-established -j ACCEPT 2>/dev/null || true
          iptables -D FORWARD -i ${cfg.lanInterface} -s ${cfg.lanCidr} -o ${cfg.wgInterface} -m comment --comment exit-node-lan-to-mullvad -j ACCEPT 2>/dev/null || true
          iptables -D FORWARD -i ${cfg.tailscaleInterface} -o ${cfg.wgInterface} -m comment --comment exit-node-tailnet-to-mullvad -j ACCEPT 2>/dev/null || true
          iptables -D FORWARD -m comment --comment exit-node-default-deny -j DROP 2>/dev/null || true
          iptables -I FORWARD -o ${cfg.lanInterface} ! -d ${cfg.lanCidr} -m comment --comment exit-node-killswitch -j DROP
          iptables -A FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -m comment --comment exit-node-established -j ACCEPT
          iptables -A FORWARD -i ${cfg.lanInterface} -s ${cfg.lanCidr} -o ${cfg.wgInterface} -m comment --comment exit-node-lan-to-mullvad -j ACCEPT
          iptables -A FORWARD -i ${cfg.tailscaleInterface} -o ${cfg.wgInterface} -m comment --comment exit-node-tailnet-to-mullvad -j ACCEPT
          iptables -A FORWARD -m comment --comment exit-node-default-deny -j DROP
        '';
        extraStopCommands = ''
          iptables -D FORWARD -o ${cfg.lanInterface} ! -d ${cfg.lanCidr} -m comment --comment exit-node-killswitch -j DROP 2>/dev/null || true
          iptables -D FORWARD -m conntrack --ctstate RELATED,ESTABLISHED -m comment --comment exit-node-established -j ACCEPT 2>/dev/null || true
          iptables -D FORWARD -i ${cfg.lanInterface} -s ${cfg.lanCidr} -o ${cfg.wgInterface} -m comment --comment exit-node-lan-to-mullvad -j ACCEPT 2>/dev/null || true
          iptables -D FORWARD -i ${cfg.tailscaleInterface} -o ${cfg.wgInterface} -m comment --comment exit-node-tailnet-to-mullvad -j ACCEPT 2>/dev/null || true
          iptables -D FORWARD -m comment --comment exit-node-default-deny -j DROP 2>/dev/null || true
        '';
      };

      nat = {
        enable = true;
        externalInterface = cfg.wgInterface;
        internalInterfaces = [ cfg.lanInterface ];
      };
    };
  }

  # Tailscale-specific configuration
  (lib.mkIf cfg.enableTailscale {
    mine.tailscale = {
      enable = true;
      ephemeral = cfg.tailscaleEphemeral;
      extraUpFlags = [
        "--advertise-exit-node"
      ];
    };

    services.tailscale = {
      useRoutingFeatures = lib.mkForce "server";
    };

    networking.nat.internalInterfaces = [ cfg.tailscaleInterface ];

    systemd.services = {
      tailscale-tailnet-routes = {
        description = "Keep tailnet routes on tailscale0";
        after = [ "tailscale-autoconnect.service" "tailscaled.service" ];
        wants = [ "tailscale-autoconnect.service" "tailscaled.service" ];
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.iproute2 pkgs.coreutils ];
        script = ''
          for _ in $(seq 1 30); do
            if ip link show ${cfg.tailscaleInterface} >/dev/null 2>&1; then
              if ip route replace ${cfg.tailnetIpv4Cidr} dev ${cfg.tailscaleInterface} \
                && ${if cfg.tailnetIpv6Cidr == null then "true" else "ip -6 route replace ${cfg.tailnetIpv6Cidr} dev ${cfg.tailscaleInterface}"}; then
                exit 0
              fi
            fi
            sleep 1
          done

          echo "${cfg.tailscaleInterface} did not become usable" >&2
          exit 1
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # GRO forwarding for exit node
      # https://tailscale.com/kb/1320/performance-best-practices#ethtool-configuration
      tailscale-network-optimizations = {
        description = "Apply network optimizations for Tailscale";
        after = [ "network.target" "tailscale.service" ];
        wantedBy = [ "multi-user.target" ];
        path = [ pkgs.iproute2 pkgs.ethtool ];
        script = ''
          ethtool -K ${cfg.lanInterface} rx-udp-gro-forwarding on rx-gro-list off || true
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # Wait for network stability
      # use iptables - nftables seems to have stability issues in LXC
      tailscaled = {
        after = [ "network-online.target" "vpn-exit-guard.service" ];
        requires = [ "vpn-exit-guard.service" ];
        wants = [ "network-online.target" ];
        environment = {
          TS_DEBUG_FIREWALL_MODE = "iptables";
        };
        serviceConfig = {
          ExecStartPre = "${pkgs.coreutils}/bin/sleep 5";
        };
      };
    };
  })
]
