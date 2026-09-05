{ lib, ... }:

{
  options.mine.alloy = {
    enable = lib.mkEnableOption "enable alloy service";

    lokiUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://localhost:3100/loki/api/v1/push";
      description = "Loki push API URL. Override for hosts that reach Loki over LAN instead of tailnet.";
      example = "https://loki.example.com/loki/api/v1/push";
    };

    lokiInsecureTls = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Skip TLS certificate verification for Loki. Use when pushing to an IP address where the cert won't match.";
    };

    lokiBearerTokenFile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional source file for a Loki bearer token loaded through a systemd credential.";
    };

    httpListenAddr = lib.mkOption {
      type = lib.types.str;
      default = "0.0.0.0:12346";
      description = "Address for Alloy's diagnostics and metrics HTTP server.";
    };

    remoteJournalPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional systemd-journal-remote directory to ingest separately from the local journal.";
      example = "/var/log/journal/remote";
    };

    legacyIncusJournalPath = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Optional legacy incus-log-collector JSON glob for relay migrations.";
      example = "/var/log/incus-journals/*.json";
    };

    incusApi = {
      enable = lib.mkEnableOption "a loopback Loki push receiver for Incus daemon events";

      listenAddress = lib.mkOption {
        type = lib.types.str;
        default = "127.0.0.1";
        description = "Listen address for the Incus Loki push receiver.";
      };

      listenPort = lib.mkOption {
        type = lib.types.port;
        default = 12347;
        description = "Listen port for the Incus Loki push receiver.";
      };
    };

    syslogListen = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Listen for UDP syslog on port 514 and forward to Loki. Enable on the host closest to network devices sending syslog.";
    };
  };
}
