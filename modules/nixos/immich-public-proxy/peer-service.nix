{ pkgs, config, peer, table, tag ? null }:
{
  description = "Reconcile the exact private Immich sharing peer";
  wantedBy = [ "multi-user.target" ];
  requires = [ "nftables.service" ];
  wants = [ "tailscaled.service" ];
  after = [ "nftables.service" "tailscaled.service" ];
  path = [ pkgs.nftables config.services.tailscale.package ];
  serviceConfig = {
    Type = "oneshot";
    ExecStart = "${pkgs.python3}/bin/python3 ${./peer_firewall.py} --peer ${peer} --table ${table}"
      + pkgs.lib.optionalString (tag != null) " --tag ${tag}";
    NoNewPrivileges = true;
    ProtectSystem = "strict";
    ProtectHome = true;
    PrivateTmp = true;
    PrivateDevices = true;
    CapabilityBoundingSet = [ "CAP_NET_ADMIN" ];
    RestrictAddressFamilies = [ "AF_UNIX" "AF_NETLINK" ];
    TimeoutStartSec = 15;
    MemoryMax = "96M";
    TasksMax = 16;
  };
}
