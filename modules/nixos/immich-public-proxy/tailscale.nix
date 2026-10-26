{ config, lib, pkgs }:
let
  cfg = config.mine.immich-public-proxy;
  adapter = cfg.tailscale;
  protectCredentials = {
    serviceConfig.InaccessiblePaths = lib.mkAfter [
      "-/etc/tailscale"
      "-/var/lib/tailscale"
      "-/run/tailscale"
    ];
  };
  peerTimer = {
    wantedBy = [ "timers.target" ];
    timerConfig = { OnBootSec = "5s"; OnUnitInactiveSec = "5s"; AccuracySec = "1s"; };
  };
in
lib.mkMerge [
  {
    assertions = [
      { assertion = config.services.tailscale.enable; message = "The IPP Tailscale adapter requires the Tailscale daemon"; }
      {
        assertion = (!cfg.enable || cfg.backendAddresses == [ ])
          && (!cfg.backend.enable || cfg.backend.allowedAddresses == [ ]);
        message = "Choose static IPP peer addresses or dynamic Tailscale discovery, not both";
      }
    ];
    mine.immich-public-proxy.networkInterface = lib.mkDefault config.services.tailscale.interfaceName;
  }
  (lib.mkIf cfg.enable {
    systemd.services = {
      immich-public-proxy = lib.recursiveUpdate protectCredentials {
        wants = [ "ipp-peer.service" ];
        after = [ "ipp-peer.service" ];
      };
      ipp-gateway = protectCredentials;
      ipp-peer = import ./tailscale/peer-service.nix {
        inherit config pkgs;
        peer = adapter.backendPeer;
        table = "ipp_origin";
      };
    };
    systemd.timers.ipp-peer = peerTimer;
  })
  (lib.mkIf cfg.backend.enable {
    systemd.services = {
      immich-share-api = lib.recursiveUpdate protectCredentials {
        wants = [ "immich-share-peer.service" ];
        after = [ "immich-share-peer.service" ];
      };
      immich-share-peer = import ./tailscale/peer-service.nix {
        inherit config pkgs;
        peer = adapter.proxyPeer;
        tag = adapter.proxyTag;
        table = "immich_share_backend";
      };
    };
    systemd.timers.immich-share-peer = peerTimer;
  })
  (lib.mkIf (cfg.enable && adapter.funnel.enable) {
    systemd.services.ipp-funnel = {
      description = "Tailscale Funnel publisher for the authenticated IPP gateway";
      wantedBy = [ "multi-user.target" "tailscaled.service" ];
      partOf = [ "tailscaled.service" ];
      requires = [ "ipp-gateway.service" "tailscaled.service" ];
      wants = [ "tailscale-autoconnect.service" ];
      after = [ "ipp-gateway.service" "tailscaled.service" "tailscale-autoconnect.service" ];
      unitConfig.ConditionPathExists = cfg.ingressEnableFile;
      serviceConfig = {
        # Foreground mode cannot silently resume from persisted --bg settings.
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
  })
]
