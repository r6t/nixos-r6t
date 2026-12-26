{ lib, cfg, nftPortSet }:

let
  extraTcpRules = lib.concatMapStringsSep "\n"
    (port: ''
      iifname "${cfg.lanInterface}" tcp dport ${toString port} accept
    '')
    cfg.nftablesAllowFromLan.extraTcpPorts;

  extraUdpRules = lib.concatMapStringsSep "\n"
    (port: ''
      iifname "${cfg.lanInterface}" udp dport ${toString port} accept
    '')
    cfg.nftablesAllowFromLan.extraUdpPorts;

  sourceTcpRules = lib.concatMapStringsSep "\n"
    (rule: ''
      iifname "${cfg.lanInterface}" ip saddr ${rule.source} tcp dport ${nftPortSet rule.ports} accept
    '')
    cfg.nftablesAllowFromLan.sourceTcpPorts;

  mssClampingRule = lib.optionalString cfg.mssClamping ''
    chain forward_mss {
      type filter hook forward priority 0; policy accept;
      oifname "${cfg.wanInterface}" tcp flags syn tcp option maxseg size set rt mtu
    }
  '';

  flowOffloadRule = lib.optionalString cfg.flowOffload ''
    flowtable f {
      hook ingress priority 0;
      devices = { "${cfg.wanInterface}", "${cfg.lanInterface}" };
    }
    chain forward_offload {
      type filter hook forward priority 5; policy accept;
      ip protocol { tcp, udp } flow add @f
    }
  '';
in
{
  networking.nftables = {
    enable = true;
    flushRuleset = false;
    tables.filter = {
      family = "inet";
      content = ''
        ${mssClampingRule}
        ${flowOffloadRule}
        chain input {
          type filter hook input priority 0; policy drop;
          iifname "lo" accept

          # before conntrack rules: DHCP clients have no established state
          iifname "${cfg.lanInterface}" udp dport 67 accept

          ct state { established, related } accept

          ct state invalid limit rate 5/minute burst 5 packets log prefix "INVALID-PKT: "
          ct state invalid drop

          # explicit log+drop though policy already drops: WAN visibility
          iifname "${cfg.wanInterface}" ct state new limit rate 5/minute burst 5 packets log prefix "WAN-INPUT-DROP: "
          iifname "${cfg.wanInterface}" ct state new drop

          iifname "${cfg.lanInterface}" ip protocol icmp accept

          iifname "${cfg.lanInterface}" tcp dport 22 accept

          iifname "${cfg.lanInterface}" tcp dport 53 accept
          iifname "${cfg.lanInterface}" udp dport 53 accept

          ${extraTcpRules}
          ${extraUdpRules}
          ${sourceTcpRules}
        }
        chain output {
          type filter hook output priority 0; policy accept;
        }
        chain forward {
          type filter hook forward priority 0; policy drop;
          ct state { established, related } accept
          # Do NOT drop INVALID here: packets get marked INVALID once their
          # conntrack entry expires (late FIN/RST from a cloud peer after
          # teardown), and dropping silently kills legitimate return traffic.
          iifname "${cfg.lanInterface}" oifname "${cfg.wanInterface}" accept
        }
      '';
    };
    tables.nat = {
      family = "ip";
      content = ''
        chain postrouting {
          type nat hook postrouting priority 100; policy accept;
          oifname "${cfg.wanInterface}" masquerade
        }
      '';
    };
  };
}
