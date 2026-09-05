{ lib, ... }:

let
  inherit (lib) mkOption types;

  notificationType = types.submodule ({ name, ... }: {
    options = {
      name = mkOption {
        type = types.str;
        default = name;
        description = "Display name used to identify the managed notification in Uptime Kuma.";
      };

      isDefault = mkOption {
        type = types.bool;
        default = false;
        description = "Select this notification by default for monitors created in the UI.";
      };

      homeserverUrl = mkOption {
        type = types.str;
        description = "Matrix client homeserver URL.";
        example = "https://matrix-client.example.com";
      };

      roomId = mkOption {
        type = types.str;
        description = "Internal Matrix room ID receiving Uptime Kuma notifications.";
        example = "!room:example.com";
      };

      accessTokenFile = mkOption {
        type = types.str;
        description = "External Matrix access-token file loaded through a systemd credential.";
        example = "/etc/uptime-kuma-matrix-token";
      };
    };
  });

  monitorType = types.submodule ({ name, ... }: {
    options = {
      name = mkOption {
        type = types.str;
        default = name;
        description = "Display name and stable reconciliation identity for the monitor.";
      };

      type = mkOption {
        type = types.enum [ "http" "tailscale-ping" ];
        default = "http";
        description = "Uptime Kuma monitor type.";
      };

      url = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "HTTP endpoint. Required for HTTP monitors.";
        example = "https://service.example.com/healthz";
      };

      hostname = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Host target. Required for Tailscale ping monitors.";
        example = "server-name";
      };

      active = mkOption {
        type = types.bool;
        default = true;
        description = "Whether Uptime Kuma should run this monitor.";
      };

      notifications = mkOption {
        type = types.nullOr (types.listOf types.str);
        default = null;
        description = "Managed notification keys. Null uses defaultNotifications.";
      };

      description = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Optional Uptime Kuma monitor description.";
      };

      interval = mkOption {
        type = types.ints.between 20 86400;
        default = 60;
        description = "Seconds between checks.";
      };

      retryInterval = mkOption {
        type = types.ints.between 20 86400;
        default = 60;
        description = "Seconds between retries while a monitor is pending.";
      };

      maxRetries = mkOption {
        type = types.ints.between 0 100;
        default = 2;
        description = "Failed retries before a monitor becomes down.";
      };

      resendInterval = mkOption {
        type = types.ints.unsigned;
        default = 0;
        description = "Checks between repeated down notifications; zero disables resends.";
      };

      timeout = mkOption {
        type = types.ints.between 1 300;
        default = 15;
        description = "Check timeout in seconds.";
      };

      maxRedirects = mkOption {
        type = types.ints.between 0 20;
        default = 10;
        description = "Maximum redirects followed by HTTP monitors.";
      };

      acceptedStatusCodes = mkOption {
        type = types.listOf types.str;
        default = [ "200-299" ];
        description = "HTTP status codes or ranges treated as successful.";
      };

      ignoreTls = mkOption {
        type = types.bool;
        default = false;
        description = "Disable TLS certificate verification for this monitor.";
      };

      domainExpiryNotification = mkOption {
        type = types.bool;
        default = false;
        description = "Enable domain-expiry notifications for this endpoint.";
      };
    };
  });
in
{
  options.mine.uptime-kuma = {
    enable = lib.mkEnableOption "Uptime Kuma with declarative monitor reconciliation";

    listenAddress = mkOption {
      type = types.str;
      default = "127.0.0.1";
      description = "Address used by Uptime Kuma and its local provisioner.";
    };

    port = mkOption {
      type = types.port;
      default = 3001;
      description = "Uptime Kuma HTTP and Socket.IO port.";
    };

    authoritative = mkOption {
      type = types.bool;
      default = false;
      description = "Delete monitors and notifications not present in this configuration.";
    };

    defaultNotifications = mkOption {
      type = types.listOf types.str;
      default = [ ];
      description = "Notification keys assigned when a monitor does not specify notifications.";
    };

    api = {
      username = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "Optional Uptime Kuma username when authentication is enabled.";
      };

      passwordFile = mkOption {
        type = types.nullOr types.str;
        default = null;
        description = "External Uptime Kuma password file loaded through a systemd credential.";
      };
    };

    notifications = mkOption {
      type = types.attrsOf notificationType;
      default = { };
      description = "Authoritative Matrix notification definitions.";
    };

    monitors = mkOption {
      type = types.attrsOf monitorType;
      default = { };
      description = "Authoritative Uptime Kuma monitor definitions.";
    };
  };
}
