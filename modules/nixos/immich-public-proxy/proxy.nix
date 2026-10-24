{ config, lib, pkgs }:

let
  cfg = config.mine.immich-public-proxy;
  bounded = import ./hardening.nix;
  gatewayConfig = pkgs.writeText "ipp-gateway.conf" ''
    daemon off;
    pid /run/ipp-gateway/nginx.pid;
    # nginx error diagnostics can include the full bearer URL, even at crit.
    error_log /dev/null crit;
    events { worker_connections 128; }
    http {
      map_hash_bucket_size 128;
      log_format metadata '$time_iso8601 status=$status bytes=$body_bytes_sent duration=$request_time';
      access_log /dev/stdout metadata;
      client_body_temp_path /run/ipp-gateway/body;
      proxy_temp_path /run/ipp-gateway/proxy;
      map $http_x_origin_verify $origin_authorized {
        default 0;
        include /run/ipp-gateway/origin-secrets.conf;
      }
      map "$request_method:$uri" $method_allowed {
        default 0;
        ~^(GET|HEAD): 1;
        ~^POST:/share/unlock$ 1;
        ~^POST:/share/[A-Za-z0-9_-]+/download$ 1;
      }
      # A fixed local key bounds total origin work, regardless of viewer headers.
      limit_req_zone $server_name zone=origin_rate:1m rate=20r/s;
      limit_conn_zone $server_name zone=origin_connections:1m;
      server {
        listen 127.0.0.1:${toString cfg.gatewayPort};
        server_name _;
        if ($origin_authorized = 0) { return 404; }
        if ($method_allowed = 0) { return 405; }
        limit_req zone=origin_rate burst=100 nodelay;
        limit_req_status 429;
        limit_conn origin_connections 32;
        limit_conn_status 429;
        client_max_body_size 1m;
        client_body_timeout 10s;
        client_header_timeout 10s;
        keepalive_timeout 15s;
        add_header Cache-Control "private, no-store, no-cache, must-revalidate" always;
        add_header Referrer-Policy "no-referrer" always;
        add_header X-Robots-Tag "noindex, nofollow, noarchive" always;
        proxy_hide_header Cache-Control;
        proxy_hide_header Expires;
        proxy_hide_header Access-Control-Allow-Origin;
        proxy_set_header Host ${lib.removePrefix "https://" cfg.publicUrl};
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header X-Forwarded-For "";
        proxy_set_header X-Origin-Verify "";
        proxy_set_header Authorization "";
        proxy_set_header Connection "";
        proxy_cookie_flags ~ secure httponly samesite=lax;
        proxy_http_version 1.1;
        proxy_buffering off;
        proxy_read_timeout 60s;
        proxy_send_timeout 60s;
        location / { proxy_pass http://127.0.0.1:${toString cfg.port}; }
      }
    }
  '';
in
{
  system.build.ippGatewayConfig = gatewayConfig;
  assertions = [
    { assertion = config.services.tailscale.enable; message = "IPP Funnel requires Tailscale"; }
    { assertion = !lib.hasPrefix "/nix/store/" cfg.originSecretFile; message = "IPP origin tokens must remain runtime secrets"; }
    { assertion = !config.networking.nftables.flushRuleset; message = "IPP requires table-scoped firewall reloads"; }
  ];

  services.immich-public-proxy = {
    enable = true;
    inherit (cfg) package port;
    immichUrl = "http://${cfg.backendPeer}:${toString cfg.backendPort}";
    openFirewall = false;
    settings = lib.recursiveUpdate
      {
        ipp = {
          allowDownload = 1;
          maxDownloadQuality = "preview";
          maxZoomQuality = "preview";
          showHomePage = false;
          allowSlugLinks = false;
          uploadUrl = "";
          shareCacheTime = 5;
          gallery.cacheTime = 0;
          responseHeaders.Cache-Control = "private, no-store";
        };
      }
      cfg.settings;
  };

  users = {
    groups.ipp = { };
    users.ipp = { isSystemUser = true; group = "ipp"; };
    groups.ipp-gateway = { };
    users.ipp-gateway = { isSystemUser = true; group = "ipp-gateway"; };
  };

  networking.nftables = {
    enable = true;
    tables.ipp_origin = {
      family = "inet";
      content = ''
        set peer4 { type ipv4_addr; }
        set peer6 { type ipv6_addr; }
        chain local_listeners {
          type filter hook input priority 20; policy accept;
          iifname != "lo" tcp dport { ${toString cfg.port}, ${toString cfg.gatewayPort} } drop
        }
        chain application_egress {
          type filter hook output priority 20; policy accept;
          meta skuid "ipp" ct direction reply accept
          meta skuid "ipp" oifname "lo" ip daddr 127.0.0.1 meta l4proto { tcp, udp } th dport 53 accept
          meta skuid "ipp" oifname "tailscale0" ip daddr @peer4 tcp dport ${toString cfg.backendPort} accept
          meta skuid "ipp" oifname "tailscale0" ip6 daddr @peer6 tcp dport ${toString cfg.backendPort} accept
          meta skuid "ipp" drop
          meta skuid "ipp-gateway" ct direction reply accept
          meta skuid "ipp-gateway" oifname "lo" ip daddr 127.0.0.1 tcp dport ${toString cfg.port} accept
          meta skuid "ipp-gateway" drop
        }
      '';
    };
  };

  systemd = {
    services = {
      immich-public-proxy = {
        requires = [ "nftables.service" ];
        wants = [ "ipp-peer.service" ];
        after = [ "nftables.service" "ipp-peer.service" ];
        environment.PUBLIC_BASE_URL = cfg.publicUrl;
        serviceConfig = bounded // {
          MemoryMax = "384M";
          CPUQuota = "100%";
          TasksMax = 64;
          InaccessiblePaths = bounded.InaccessiblePaths ++ [ "-/run/ipp-gateway" "-/etc/immich-public-proxy" cfg.originSecretFile ];
        };
      };
      ipp-peer = import ./peer-service.nix {
        inherit config pkgs;
        peer = cfg.backendPeer;
        table = "ipp_origin";
      };
      ipp-gateway = {
        description = "Loopback-only authenticated Immich sharing ingress";
        wantedBy = [ "multi-user.target" ];
        requires = [ "nftables.service" "immich-public-proxy.service" ];
        after = [ "nftables.service" "immich-public-proxy.service" ];
        unitConfig.ConditionPathExists = cfg.funnelEnableFile;
        serviceConfig = bounded // {
          User = "ipp-gateway";
          Group = "ipp-gateway";
          RuntimeDirectory = "ipp-gateway";
          RuntimeDirectoryMode = "0700";
          LoadCredential = [ "origin-secrets:${cfg.originSecretFile}" ];
          InaccessiblePaths = bounded.InaccessiblePaths ++ [ "-/etc/immich-public-proxy" cfg.originSecretFile ];
          ExecStartPre = "${pkgs.python3}/bin/python3 ${./prepare_gateway.py}";
          ExecStart = "${pkgs.nginx}/bin/nginx -e stderr -p /run/ipp-gateway/ -c ${gatewayConfig}";
          RestrictAddressFamilies = [ "AF_INET" "AF_UNIX" ];
          Restart = "on-failure";
          RestartSec = 5;
          MemoryMax = "96M";
          TasksMax = 16;
        };
      };
      ipp-funnel = {
        description = "Public Tailscale Funnel to the authenticated IPP gateway";
        wantedBy = [ "multi-user.target" "tailscaled.service" ];
        partOf = [ "tailscaled.service" ];
        requires = [ "ipp-gateway.service" "tailscaled.service" ];
        wants = [ "tailscale-autoconnect.service" ];
        after = [ "ipp-gateway.service" "tailscaled.service" "tailscale-autoconnect.service" ];
        unitConfig.ConditionPathExists = cfg.funnelEnableFile;
        serviceConfig = {
          # Foreground Funnel is scoped to this process, not a durable --bg
          # configuration that could resume before the runtime marker is checked.
          Type = "simple";
          ExecStartPre = "-${config.services.tailscale.package}/bin/tailscale funnel --https=443 off";
          ExecStart = "${config.services.tailscale.package}/bin/tailscale funnel --yes --https=443 http://127.0.0.1:${toString cfg.gatewayPort}";
          TimeoutStartSec = 30;
          Restart = "on-failure";
          RestartSec = 15;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          RestrictAddressFamilies = [ "AF_UNIX" ];
        };
      };
    };
    timers.ipp-peer = {
      wantedBy = [ "timers.target" ];
      timerConfig = { OnBootSec = "5s"; OnUnitInactiveSec = "5s"; AccuracySec = "1s"; };
    };
  };
}
