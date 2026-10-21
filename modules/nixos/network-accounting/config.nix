{ config, pkgs }:
let
  cfg = config.mine.network-accounting;
  settings = pkgs.writeText "network-accounting.json" (builtins.toJSON cfg);
  scripts = ./.;
  textfile = "/var/lib/prometheus-node-exporter/textfile";
  sampleCommand = "${pkgs.python3}/bin/python3 ${scripts}/sampler.py --config ${settings} --output /run/network-accounting/snapshot.json";
  hardening = {
    Type = "oneshot";
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    LockPersonality = true;
    RestrictSUIDSGID = true;
    RestrictRealtime = true;
    RestrictNamespaces = true;
    MemoryMax = "256M";
    TasksMax = 16;
    TimeoutStartSec = 30;
    UMask = "0022";
  };
in
{
  assertions = [
    {
      assertion = !(config.mine.home-router.flowOffload or false);
      message = "network-accounting requires flow offload disabled";
    }
    {
      assertion = !config.networking.nftables.flushRuleset;
      message = "network-accounting requires table-scoped firewall reloads (flushRuleset = false)";
    }
  ];
  users = {
    groups.network-accounting = { };
    users.network-accounting = {
      isSystemUser = true;
      group = "network-accounting";
      extraGroups = [ "systemd-journal" ];
    };
  };
  services.prometheus.exporters.node.extraFlags = [ "--collector.textfile.directory=${textfile}" ];
  systemd = {
    tmpfiles.rules = [
      "d ${textfile} 0755 network-accounting network-accounting - -"
      "d /run/network-accounting 0755 root root - -"
    ];
    services = {
      network-accounting-tables = {
        description = "Own the passive network accounting table lifecycle";
        # The periodic sampler reconciles rule changes. A friendly-name or
        # collector-code update must not stop the owner and erase raw counters.
        restartIfChanged = false;
        wantedBy = [ "multi-user.target" ];
        after = [ "network.target" "nftables.service" "firewall.service" ];
        path = [ pkgs.nftables pkgs.wireguard-tools ];
        serviceConfig = hardening // {
          RemainAfterExit = true;
          ExecStart = sampleCommand;
          ExecStop = "${sampleCommand} --remove";
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
          RestrictAddressFamilies = [ "AF_NETLINK" "AF_UNIX" ];
          ReadWritePaths = [ "/run/network-accounting" ];
        };
      };
      network-accounting-sample = {
        description = "Sample fixed passive network accounting tables";
        requires = [ "network-accounting-tables.service" ];
        after = [ "network-accounting-tables.service" ];
        path = [ pkgs.nftables pkgs.wireguard-tools ];
        serviceConfig = hardening // {
          ExecStart = sampleCommand;
          CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
          RestrictAddressFamilies = [ "AF_NETLINK" "AF_UNIX" ];
          ReadWritePaths = [ "/run/network-accounting" ];
        };
      };
      network-accounting = {
        description = "Persist client identities, traffic, and passive investigation events";
        requires = [ "network-accounting-sample.service" ];
        after = [ "network-accounting-sample.service" ];
        path = [ pkgs.iproute2 pkgs.systemd config.services.tailscale.package ];
        serviceConfig = hardening // {
          User = "network-accounting";
          Group = "network-accounting";
          TasksMax = 32;
          StateDirectory = "network-accounting";
          StateDirectoryMode = "0750";
          ExecStart = "${pkgs.python3}/bin/python3 ${scripts}/collector.py --config ${settings} --state /var/lib/network-accounting --output ${textfile}/network_accounting.prom";
          CapabilityBoundingSet = "";
          RestrictAddressFamilies = [ "AF_NETLINK" "AF_UNIX" ];
          ReadWritePaths = [ textfile ];
        };
      };
    };
    timers.network-accounting = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "30s";
        OnUnitActiveSec = "${toString cfg.interval}s";
        AccuracySec = "1s";
      };
    };
  };
}
