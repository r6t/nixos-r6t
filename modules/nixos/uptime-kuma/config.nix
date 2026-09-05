{ lib, config, pkgs, ... }:

let
  cfg = config.mine.uptime-kuma;
  credentialName = name: "notification-${name}";
  selectedNotifications = monitor:
    if monitor.notifications == null then cfg.defaultNotifications else monitor.notifications;
  notificationNames = builtins.attrNames cfg.notifications;
  monitorNames = builtins.attrNames cfg.monitors;
  provisionerPython = pkgs.python3.withPackages (pythonPackages:
    [ pythonPackages.python-socketio ]
    ++ pythonPackages.python-socketio.optional-dependencies.client);
  desiredConfig = pkgs.writeText "uptime-kuma-provision.json" (builtins.toJSON {
    api = {
      url = "http://${cfg.listenAddress}:${toString cfg.port}";
      inherit (cfg.api) username;
      passwordCredential = lib.optionalString (cfg.api.passwordFile != null) "api-password";
    };
    inherit (cfg) authoritative;
    expectedVersion = lib.getVersion config.services.uptime-kuma.package;
    notifications = lib.mapAttrsToList
      (key: notification: {
        inherit key;
        inherit (notification) name isDefault homeserverUrl roomId;
        accessTokenCredential = credentialName key;
      })
      cfg.notifications;
    monitors = lib.mapAttrsToList
      (key: monitor: {
        inherit key;
        inherit (monitor)
          name
          type
          url
          hostname
          active
          description
          interval
          retryInterval
          maxRetries
          resendInterval
          timeout
          maxRedirects
          acceptedStatusCodes
          ignoreTls
          domainExpiryNotification
          ;
        notifications = selectedNotifications monitor;
      })
      cfg.monitors;
  });
  notificationCredentials = lib.mapAttrsToList
    (key: notification: "${credentialName key}:${notification.accessTokenFile}")
    cfg.notifications;
  apiCredential = lib.optional
    (cfg.api.passwordFile != null)
    "api-password:${cfg.api.passwordFile}";
  monitorAssertions = lib.concatMap
    (name:
      let
        monitor = cfg.monitors.${name};
        notifications = selectedNotifications monitor;
      in
      [
        {
          assertion = monitor.type != "http" || monitor.url != null;
          message = "mine.uptime-kuma.monitors.${name}.url is required for HTTP monitors";
        }
        {
          assertion = monitor.type != "tailscale-ping" || monitor.hostname != null;
          message = "mine.uptime-kuma.monitors.${name}.hostname is required for Tailscale ping monitors";
        }
        {
          assertion = lib.all (notification: builtins.hasAttr notification cfg.notifications) notifications;
          message = "mine.uptime-kuma.monitors.${name} references an undeclared notification";
        }
      ])
    monitorNames;
in
{
  assertions = [
    {
      assertion = (cfg.api.username == null) == (cfg.api.passwordFile == null);
      message = "mine.uptime-kuma.api.username and passwordFile must be configured together";
    }
    {
      assertion = lib.all (name: builtins.match "^[A-Za-z0-9_.-]+$" name != null) notificationNames;
      message = "mine.uptime-kuma notification keys may contain only letters, numbers, dot, underscore, and hyphen";
    }
    {
      assertion = lib.length (lib.unique (lib.mapAttrsToList (_: value: value.name) cfg.monitors)) == lib.length monitorNames;
      message = "mine.uptime-kuma monitor names must be unique";
    }
    {
      assertion = lib.length (lib.unique (lib.mapAttrsToList (_: value: value.name) cfg.notifications)) == lib.length notificationNames;
      message = "mine.uptime-kuma notification names must be unique";
    }
  ] ++ monitorAssertions;

  services.uptime-kuma = {
    enable = true;
    settings = {
      HOST = cfg.listenAddress;
      PORT = toString cfg.port;
    };
  };

  systemd.services = {
    uptime-kuma.wants = [ "uptime-kuma-provision.service" ];

    uptime-kuma-provision = {
      description = "Reconcile declarative Uptime Kuma monitors and notifications";
      after = [ "uptime-kuma.service" ];
      requires = [ "uptime-kuma.service" ];
      partOf = [ "uptime-kuma.service" ];
      wantedBy = [ "multi-user.target" ];
      restartTriggers = [ desiredConfig ./provision.py ];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${provisionerPython}/bin/python ${./provision.py} ${desiredConfig}";
        LoadCredential = notificationCredentials ++ apiCredential;
        Restart = "on-failure";
        RestartSec = 10;
        TimeoutStartSec = 120;
        DynamicUser = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        NoNewPrivileges = true;
        PrivateDevices = true;
        PrivateTmp = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHome = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
      };
    };
  };
}
