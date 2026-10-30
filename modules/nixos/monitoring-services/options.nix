{ lib, ... }:

{
  options.mine.monitoring-services = {
    enable = lib.mkEnableOption "enable monitoring stack (Grafana, Loki, and Prometheus)";

    dataDir = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/monitoring";
      description = "Root directory for all monitoring service data storage";
      example = "/srv/monitoring";
    };

    grafana = {
      datasourceUids = {
        prometheus = lib.mkOption {
          type = lib.types.str;
          default = "prometheus";
          description = "Provisioned Prometheus UID. Retain an existing installation's UID to preserve dashboards and avoid unsupported UID changes during provisioning.";
        };
        loki = lib.mkOption {
          type = lib.types.str;
          default = "loki";
          description = "Provisioned Loki UID. Use the existing installation's UID when adopting an existing Grafana database.";
        };
      };
      networkDashboards = {
        enable = lib.mkEnableOption "provision network investigation dashboards";
        routerTitle = lib.mkOption { type = lib.types.str; default = "Router / LAN Clients"; };
        routerNode = lib.mkOption { type = lib.types.str; default = "router"; };
        wanInterface = lib.mkOption { type = lib.types.str; default = "wan0"; };
        lanInterface = lib.mkOption { type = lib.types.str; default = "lan0"; };
      };
      httpPort = lib.mkOption {
        type = lib.types.port;
        default = 3099;
        description = "HTTP port for Grafana web interface";
      };

      domain = lib.mkOption {
        type = lib.types.str;
        description = "Domain name for Grafana";
        example = "grafana.example.com";
      };

      oidc = {
        signoutRedirectUrl = lib.mkOption {
          type = lib.types.str;
          description = "OIDC signout redirect URL";
          example = "https://pid.example.com/";
        };

        authUrl = lib.mkOption {
          type = lib.types.str;
          description = "OIDC authorization URL";
          example = "https://pid.example.com/authorize";
        };

        tokenUrl = lib.mkOption {
          type = lib.types.str;
          description = "OIDC token URL";
          example = "https://pid.example.com/api/oidc/token";
        };

        apiUrl = lib.mkOption {
          type = lib.types.str;
          description = "OIDC user info API URL";
          example = "https://pid.example.com/api/oidc/userinfo";
        };
      };
    };

    loki = {
      httpListenPort = lib.mkOption {
        type = lib.types.port;
        default = 3030;
        description = "HTTP listen port for Loki";
      };

      retentionDays = lib.mkOption {
        type = lib.types.int;
        default = 30;
        description = "Log retention period in days";
      };
    };

    alertmanager = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = "Enable Alertmanager plus the Loki ruler that feeds it";
      };

      httpPort = lib.mkOption {
        type = lib.types.port;
        default = 9093;
        description = "HTTP listen port for Alertmanager (loopback only)";
      };

      ntfyBridgePort = lib.mkOption {
        type = lib.types.port;
        default = 9094;
        description = "Loopback port for the alertmanager-ntfy bridge";
      };

      ntfyBaseUrl = lib.mkOption {
        type = lib.types.str;
        default = "https://ntfy.r6t.io";
        description = "ntfy server base URL for alert notifications";
      };

      ntfyTopic = lib.mkOption {
        type = lib.types.str;
        default = "lab-alerts";
        description = "ntfy topic lab alerts are published to";
      };

      rules = lib.mkOption {
        type = lib.types.listOf lib.types.attrs;
        default = [ ];
        description = "Loki ruler alert groups (Prometheus/Loki rule format)";
      };
    };

    prometheus = {
      retentionSize = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Optional Prometheus retained-block size limit; WAL/head need additional space.";
      };
      networkTargets = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Dedicated 15-second network node-exporter targets mapped to stable observer names. Exclude them from generic scrape lists.";
      };
      alloyTargets = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Alloy diagnostic endpoints mapped to stable observer names.";
      };
      httpPort = lib.mkOption {
        type = lib.types.port;
        default = 9001;
        description = "HTTP port for Prometheus";
      };

      retentionTime = lib.mkOption {
        type = lib.types.str;
        default = "30d";
        description = "Metrics retention time";
      };

      scrapeTargets = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "List of physical node-exporter scrape targets (host:port format)";
        example = [ "host-a:9000" "host-b:9000" "192.168.1.1:9000" ];
      };

      containerScrapeTargets = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "List of container node-exporter scrape targets (host:port format)";
        example = [ "localhost:9000" ];
      };

      incusMetricsTargets = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        description = "List of incus metrics endpoints (host:port format). Requires core.metrics_address and core.metrics_authentication=false set on the incus host.";
        example = [ "incus-host:9101" ];
      };

      addressLabelMap = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        default = { };
        description = "Map address-only scrape targets to display labels, for example router IP to hostname.";
        example = { "192.168.1.1" = "router"; };
      };
    };
  };
}
