{ lib, cfg }:

{
  services = {
    resolved.enable = lib.mkForce false;

    dnsmasq = {
      enable = true;
      resolveLocalQueries = false;
      settings = {
        # Bind to interfaces as they come up (timing fix)
        bind-dynamic = true;

        listen-address = [ "127.0.0.1" cfg.lanGatewayIP ];

        address = cfg.dns.dnsmasqAddresses;

        interface = cfg.lanInterface;

        # DNS Configuration only (DHCP handled by systemd-networkd)
        no-resolv = true;
        no-poll = true;
        no-hosts = true;
        cache-size = 10000;
        no-negcache = true;
        dns-forward-max = 1500;
        domain-needed = true;

        log-queries = true;

        server = [ cfg.dns.upstreamServer ];
      };
    };

    nextdns = lib.mkIf (cfg.dns.nextdnsConfigFile != null) {
      enable = true;
      arguments = [
        "-config-file"
        cfg.dns.nextdnsConfigFile
        "-listen"
        "127.0.0.1:5353"
      ];
    };
  };

  systemd.network = {
    networks."10-wan" = {
      matchConfig.Name = cfg.wanInterface;
      networkConfig = {
        DHCP = "ipv4";
      };
      linkConfig.RequiredForOnline = "routable";
    };

    networks."20-lan" = {
      matchConfig.Name = cfg.lanInterface;
      address = [ cfg.lanAddress ];

      networkConfig = {
        ConfigureWithoutCarrier = true;
        DHCPServer = true;
        LinkLocalAddressing = "ipv4";
      };
      linkConfig = {
        ActivationPolicy = "always-up";
        ARP = true;
      };

      dhcpServerConfig = {
        PoolOffset = cfg.dhcpServer.poolOffset;
        PoolSize = cfg.dhcpServer.poolSize;
        DNS = [ cfg.lanGatewayIP ];
        EmitRouter = true;
      };

      dhcpServerStaticLeases = map
        (lease: {
          inherit (lease) MACAddress Address;
        })
        cfg.dhcpServer.staticLeases;
    };
  };
}
