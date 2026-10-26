{ config, lib, pkgs }:

let
  cfg = config.mine.immich-public-proxy.backend;
  bounded = import ./hardening.nix;
  peerSets = import ./address-sets.nix { inherit lib; addresses = cfg.allowedAddresses; };
  interfaceMatch = lib.optionalString (config.mine.immich-public-proxy.networkInterface != null)
    ''iifname "${config.mine.immich-public-proxy.networkInterface}" '';
  backendConfig = pkgs.writeText "immich-share-api.conf" ''
    daemon off;
    pid /run/immich-share-api/nginx.pid;
    error_log /dev/null crit;
    events { worker_connections 128; }
    http {
      access_log off;
      client_body_temp_path /run/immich-share-api/body;
      proxy_temp_path /run/immich-share-api/proxy;
      map $arg_key $valid_share_key {
        default 0;
        "~^[A-Za-z0-9_-]{40,256}$" 1;
      }
      map $cookie_immich_shared_link_token $share_cookie {
        default "immich_shared_link_token=$cookie_immich_shared_link_token";
        "" "";
      }
      server {
        listen 0.0.0.0:${toString cfg.port};
        listen [::]:${toString cfg.port};
        server_name _;
        client_max_body_size 16k;
        client_body_timeout 10s;
        add_header Cache-Control "private, no-store" always;
        proxy_hide_header Cache-Control;
        proxy_hide_header Expires;
        proxy_set_header Host 127.0.0.1;
        proxy_set_header Authorization "";
        proxy_set_header X-Api-Key "";
        proxy_set_header X-HTTP-Method-Override "";
        proxy_set_header X-HTTP-Method "";
        proxy_set_header X-Method-Override "";
        proxy_set_header Cookie $share_cookie;
        proxy_set_header Connection "";
        proxy_http_version 1.1;
        proxy_buffering off;
        proxy_read_timeout 60s;
        location ~ ^/api/server/(ping|version)$ {
          limit_except GET { deny all; }
          proxy_pass http://127.0.0.1:${toString cfg.immichPort};
        }
        location = /api/shared-links/login {
          if ($valid_share_key = 0) { return 404; }
          limit_except POST { deny all; }
          proxy_pass http://127.0.0.1:${toString cfg.immichPort};
        }
        location ~ "^/api/(shared-links/me|timeline/buckets?|assets/[0-9a-f-]{36}(/thumbnail|/original|/video/playback)?)$" {
          if ($valid_share_key = 0) { return 404; }
          limit_except GET { deny all; }
          proxy_pass http://127.0.0.1:${toString cfg.immichPort};
        }
        location / { return 404; }
      }
    }
  '';
in
{
  system.build.immichShareBackendConfig = backendConfig;
  assertions = [
    { assertion = config.mine.immich-public-proxy.networkInterface != null; message = "The share API requires an explicit trusted networkInterface or a network adapter"; }
    { assertion = cfg.port != cfg.immichPort; message = "The share-only and full Immich listeners must use distinct ports"; }
    { assertion = !config.networking.nftables.flushRuleset; message = "The share-only backend requires table-scoped firewall reloads"; }
  ];
  users = {
    groups.immich-share-api = { };
    users.immich-share-api = { isSystemUser = true; group = "immich-share-api"; };
  };
  networking.nftables = {
    enable = true;
    # Runtime rules retain the username; only the sandbox check needs a number.
    preCheckRuleset = ''
      sed -i 's/meta skuid "immich-share-api"/meta skuid 0/g' ruleset.conf
    '';
    tables.immich_share_backend = {
      family = "inet";
      content = ''
        ${peerSets}
        chain private_ingress {
          type filter hook input priority 20; policy accept;
          tcp dport ${toString cfg.port} iifname "lo" accept
          tcp dport ${toString cfg.port} ${interfaceMatch}ip saddr @peer4 accept
          tcp dport ${toString cfg.port} ${interfaceMatch}ip6 saddr @peer6 accept
          tcp dport ${toString cfg.port} drop
        }
        chain backend_egress {
          type filter hook output priority 20; policy accept;
          meta skuid "immich-share-api" ct direction reply accept
          meta skuid "immich-share-api" oifname "lo" ip daddr 127.0.0.1 tcp dport ${toString cfg.immichPort} accept
          meta skuid "immich-share-api" drop
        }
      '';
    };
  };
  systemd = {
    services = {
      immich-share-api = {
        description = "Private share-only Immich API for the isolated public proxy";
        wantedBy = [ "multi-user.target" ];
        requires = [ "nftables.service" ];
        wants = [ "immich-server.service" ];
        after = [ "nftables.service" "immich-server.service" ];
        serviceConfig = bounded // {
          User = "immich-share-api";
          Group = "immich-share-api";
          RuntimeDirectory = "immich-share-api";
          RuntimeDirectoryMode = "0700";
          ExecStart = "${pkgs.nginx}/bin/nginx -e stderr -p /run/immich-share-api/ -c ${backendConfig}";
          InaccessiblePaths = bounded.InaccessiblePaths ++ [ "/mnt" "-/var/lib/immich" "-/var/lib/postgresql" "-/run/postgresql" ];
          RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
          Restart = "on-failure";
          RestartSec = 5;
          MemoryMax = "96M";
          TasksMax = 16;
        };
      };
    };
  };
}
