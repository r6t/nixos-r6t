{ config, lib, pkgs }:
let
  cfg = config.mine.tailscale.egress;
  settings = pkgs.writeText "tailnet-workload-egress.json" (builtins.toJSON ({
    mode = "client";
    tailnetInterface = config.services.tailscale.interfaceName;
  } // cfg));
  guard = "tailnet-egress-guard.service";
  reconcile = "tailnet-exit-reconcile.service";
  bounded = {
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    RestrictNamespaces = true;
    RestrictSUIDSGID = true;
    RestrictRealtime = true;
    LockPersonality = true;
    RestrictAddressFamilies = [ "AF_NETLINK" "AF_UNIX" ];
    MemoryMax = "128M";
    TasksMax = 32;
    TimeoutStartSec = 20;
  };
in
{
  assertions = [
    { assertion = builtins.match "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?" cfg.exitNode != null; message = "Required exit must be one canonical lowercase DNS label"; }
    { assertion = cfg.backupExitNode == null || builtins.match "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?" cfg.backupExitNode != null; message = "Backup exit must be one canonical lowercase DNS label"; }
    { assertion = cfg.exitNode != null || cfg.backupExitNode == null; message = "A backup exit requires a canonical exit"; }
    { assertion = !config.networking.nftables.flushRuleset; message = "Required egress needs table-scoped firewall reloads"; }
    { assertion = !(lib.any (lib.hasPrefix "--exit-node=") config.services.tailscale.extraUpFlags); message = "Use mine.tailscale.egress.exitNode for required workloads"; }
  ];
  services.tailscale.useRoutingFeatures = lib.mkDefault "client";
  systemd = {
    # networkd starts after the early guard and otherwise removes its owned bridge
    # policy rules as foreign. Routing-policy ownership stays with this guard.
    network.config.networkConfig = lib.mkIf (cfg.localNetworks != [ ]) {
      ManageForeignRoutingPolicyRules = false;
    };
    services = {
      tailnet-egress-guard = {
        description = "Persistent fail-closed workload egress and backend ingress";
        wantedBy = [ "sysinit.target" ];
        wants = [ "network-pre.target" ];
        before = [ "network-pre.target" "tailscaled.service" "docker.service" ];
        after = [ "systemd-modules-load.service" ];
        unitConfig.DefaultDependencies = false;
        path = [ pkgs.nftables pkgs.iproute2 ];
        serviceConfig = bounded // {
          Type = "oneshot";
          RemainAfterExit = true;
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
          ExecStart = "${pkgs.python3}/bin/python3 ${./egress_guard.py} --config ${settings}";
        };
        # No ExecStop: logout, daemon failure, and shutdown must retain the guard.
      };
      tailscaled = { requires = [ guard ]; after = [ guard ]; };
      tailnet-exit-reconcile = {
        description = "Follow the required canonical exit across ephemeral replacements";
        wantedBy = [ "multi-user.target" ];
        requires = [ guard ];
        wants = [ "tailscale-autoconnect.service" ];
        after = [ guard "tailscale-autoconnect.service" ];
        path = [ config.services.tailscale.package pkgs.iproute2 ];
        serviceConfig = bounded // {
          Type = "oneshot";
          RuntimeDirectory = "tailnet-egress";
          RuntimeDirectoryPreserve = true;
          # Host routes pin tunnel-only DNS servers to the selected exit;
          # the reconciler owns these main-table routes, not tailscaled.
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
          ExecStart = "${pkgs.python3}/bin/python3 ${./required_exit.py} --config ${settings} --status-file /run/tailnet-egress/status.json";
        };
      };
    } // lib.genAttrs cfg.workloadUnits (_: {
      requires = [ guard ];
      wants = [ reconcile ];
      after = [ guard reconcile ];
    });
    timers.tailnet-exit-reconcile = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "30s";
        OnUnitInactiveSec = "${toString cfg.reconcileInterval}s";
        AccuracySec = "1s";
      };
    };
  };
}
