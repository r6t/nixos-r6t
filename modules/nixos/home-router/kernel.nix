{ lib, cfg }:

{
  boot = {
    kernel.sysctl = {
      "net.ipv4.conf.all.forwarding" = 1;
      "net.ipv6.conf.all.forwarding" = 0;
      # Accept out-of-window TCP without marking INVALID: the AP proxies
      # RST/FIN for idle clients, corrupting conntrack and killing cloud returns.
      "net.netfilter.nf_conntrack_tcp_be_liberal" = 1;

      "net.ipv4.conf.all.rp_filter" = 2; # Loose mode for router/DHCP compatibility
      "net.ipv4.conf.all.accept_source_route" = 0;
      "net.ipv4.icmp_echo_ignore_broadcasts" = 1;
      "net.ipv4.conf.all.log_martians" = 1;
    };
    kernelModules = lib.mkIf cfg.cake.enable [ "sch_cake" "ifb" "act_mirred" ];
  };
}
