{ lib, config, pkgs, ... }:
{
  config = {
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
      # For ephemeral nodes, logout on stop to ensure immediate removal from the tailnet
      tailscaled.serviceConfig.ExecStop = lib.mkIf config.mine.tailscale.ephemeral (
        pkgs.writeShellScript "tailscale-logout" ''
          ${config.services.tailscale.package}/bin/tailscale logout || true
        ''
      );

      # Explicitly run 'tailscale up' if an authKeyFile is provided.
      # This is required for headless auto-joining on first boot or relaunch.
      tailscale-autoconnect = lib.mkIf (config.mine.tailscale.authKeyFile != null) {
        description = "Automatic Tailscale login";
        after = [ "tailscaled.service" "network-online.target" ];
        wants = [ "tailscaled.service" "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
        path = [ config.services.tailscale.package pkgs.gnugrep pkgs.coreutils ];
        script = ''
          # Wait for tailscaled to be ready (status returns 0 or 1 when daemon is alive)
          until tailscale status >/dev/null 2>&1 || [ $? -eq 1 ]; do
            sleep 1
          done

          # Check if already authenticated
          if tailscale status | grep -q "Logged out"; then
            echo "Authenticating with authKeyFile..."
            tailscale up --auth-key=${lib.escapeShellArg "file:${config.mine.tailscale.authKeyFile}"} ${lib.concatStringsSep " " config.services.tailscale.extraUpFlags}
          else
            echo "Already authenticated, ensuring flags are up to date..."
            tailscale up ${lib.concatStringsSep " " config.services.tailscale.extraUpFlags}
          fi
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
      };

      # All containers benefit from syncing their Tailscale name from the cloud-init seed,
      # preventing naming collisions (like -1 suffixes) and ensuring consistency.
      tailscale-set-hostname = lib.mkIf config.boot.isContainer {
        description = "Set system and Tailscale hostname from cloud-init seed";
        after = [ "tailscale-autoconnect.service" "tailscaled.service" "cloud-final.service" ];
        wants = [ "tailscale-autoconnect.service" ];
        wantedBy = [ "multi-user.target" ];
        path = [ config.services.tailscale.package pkgs.hostname ];
        script = ''
          SEED="/var/lib/cloud/seed/nocloud/meta-data"
          if [ -f "$SEED" ]; then
            NAME=$(${pkgs.gnugrep}/bin/grep '^local-hostname:' "$SEED" | ${pkgs.coreutils}/bin/cut -d' ' -f2)
            if [ -n "$NAME" ]; then
              echo "Setting system and Tailscale hostname to $NAME"
              hostname "$NAME"
              tailscale set --hostname="$NAME"
              exit 0
            fi
          fi
          echo "WARNING: Could not read hostname from $SEED, skipping"
        '';
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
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
  };
}
