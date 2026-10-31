{ lib, config, pkgs, ... }:
let
  cfg = config.mine.tailscale;
  # Keep required_exit.py alongside session.py for the post-enrollment import.
  session = "${pkgs.python3}/bin/python3 ${./.}/session.py";
  sessionConfig = pkgs.writeText "tailscale-session.json" (builtins.toJSON {
    hostname = config.networking.hostName;
    seed = if config.boot.isContainer then "/var/lib/cloud/seed/nocloud/meta-data" else null;
    auth_key_file = cfg.authKeyFile;
    flags = config.services.tailscale.extraUpFlags;
    managed_exit = cfg.egress.exitNode != null;
  });
in
{
  config = lib.mkMerge [{
    services.tailscale = {
      enable = true;
      extraUpFlags = lib.unique (
        config.mine.tailscale.extraUpFlags
        ++ [ "--accept-dns=${if config.mine.tailscale.acceptDns then "true" else "false"}" ]
      );
      # Use memory-only state for ephemeral nodes. This ensures machine keys aren't
      # persisted to disk and triggers an automatic logout on service stop (Tailscale v1.30+).
      extraDaemonFlags = lib.optionals config.mine.tailscale.ephemeral [ "--state=mem:" ];
    };

    # Keep mesh consumers on provider-neutral short names while Tailscale is the
    # active DNS adapter. A future mesh module can provide the same interface.
    services.dnsmasq.settings = lib.mkIf config.boot.isContainer {
      domain-needed = lib.mkForce false;
      server = [
        "/ts.net/100.100.100.100"
        "//100.100.100.100"
      ];
    };

    systemd.services = {
      # Ephemeral guests hold their machine key only in memory; relaunch.py's
      # depart_tailnet logs them out explicitly before stop/delete. No ExecStop
      # logout is used - it was redundant with depart_tailnet and made every
      # container stop wait on a control-plane round-trip mid-shutdown.
      # (tailscaled is left at its default stop behaviour for ephemeral nodes.)

      # Explicitly run 'tailscale up' if an authKeyFile is provided.
      # This is required for headless auto-joining on first boot or relaunch.
      tailscale-autoconnect = lib.mkIf (config.mine.tailscale.authKeyFile != null) {
        description = "Automatic Tailscale login";
        after = [ "tailscaled.service" "network-online.target" ];
        wants = [ "tailscaled.service" "network-online.target" ];
        partOf = [ "tailscaled.service" ];
        wantedBy = [ "multi-user.target" "tailscaled.service" ];
        path = [ config.services.tailscale.package pkgs.hostname ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${session} up --config ${sessionConfig}";
          TimeoutStartSec = 100;
          Restart = "on-failure";
          RestartSec = "5s";
        };
      };
    };

    networking = {
      # allow tailnet traffic
      firewall.trustedInterfaces = [ "tailscale0" ];
      # prevent nixos rebuilds getting hung up on network manager checking tailscale interface
      networkmanager.settings = {
        keyfile = {
          unmanaged-devices = "interface-name:tailscale0";
        };
      };
    };
  }
    (lib.mkIf (cfg.egress.exitNode != null) (import ./egress.nix { inherit config lib pkgs; }))];
}
