{ lib, config, pkgs, ... }:

let
  cfg = config.mine.alloy;
  lokiBearerToken = lib.optionalString (cfg.lokiBearerTokenFile != null) ''
    bearer_token_file = "/run/credentials/alloy.service/loki-bearer-token"
  '';
  remoteJournalBlock = lib.optionalString (cfg.remoteJournalPath != null) ''
    // Journals received by systemd-journal-remote are deliberately separate
    // from this host's local journal.
    loki.source.journal "remote" {
      path          = ${builtins.toJSON cfg.remoteJournalPath}
      forward_to    = [loki.process.network_events.receiver]
      relabel_rules = loki.relabel.journal.rules
      labels        = { source = "incus" }
      max_age       = "720h"
    }
  '';
  incusApiBlock = lib.optionalString cfg.incusApi.enable ''
    // Incus daemon lifecycle, logging, and network ACL events. This receiver
    // is intended to be bound to host loopback only.
    loki.source.api "incus_daemon" {
      http {
        listen_address       = ${builtins.toJSON cfg.incusApi.listenAddress}
        listen_port          = ${toString cfg.incusApi.listenPort}
        server_idle_timeout  = "30s"
        server_read_timeout  = "10s"
        server_write_timeout = "10s"
      }
      forward_to             = [loki.write.grafana_loki.receiver]
      labels                 = { source = "incus-daemon" }
      max_send_message_size  = "1MiB"
      use_incoming_timestamp = true
    }
  '';
  syslogBlock = ''
    // Syslog from network devices.
    loki.source.syslog "network_devices" {
      listener {
        address  = "0.0.0.0:514"
        protocol = "udp"
      }
      forward_to = [loki.process.syslog_relabel.receiver]
    }

    loki.process "syslog_relabel" {
      forward_to = [loki.write.grafana_loki.receiver]

      stage.static_labels {
        values = {
          source = "syslog",
        }
      }
    }
  '';

  alloyConfig = builtins.replaceStrings
    [ "@@LOKI_URL@@" "@@LOKI_BEARER_TOKEN@@" "@@LOKI_TLS_INSECURE@@" ]
    [ cfg.lokiUrl lokiBearerToken (lib.boolToString cfg.lokiInsecureTls) ]
    (builtins.readFile ./config.alloy)
  + remoteJournalBlock
  + incusApiBlock
  + (lib.optionalString cfg.syslogListen syslogBlock);
in
{
  environment.etc."alloy/config.alloy" = {
    text = alloyConfig;
  };

  services.alloy = {
    enable = true;
    extraFlags = [
      "--server.http.listen-addr=${cfg.httpListenAddr}"
      "--disable-reporting"
    ];
  };

  systemd.services.alloy = {
    # Alloy dlopens libsystemd. Its packaged minimal library omits journal
    # compression support and silently sees compressed journals as empty.
    environment.LD_LIBRARY_PATH = lib.makeLibraryPath [ pkgs.systemd ];
    serviceConfig = lib.mkMerge [
      (lib.mkIf cfg.syslogListen {
        AmbientCapabilities = [ "CAP_NET_BIND_SERVICE" ];
        CapabilityBoundingSet = [ "CAP_NET_BIND_SERVICE" ];
      })
      (lib.mkIf (cfg.remoteJournalPath != null) {
        SupplementaryGroups = [ "systemd-journal-remote" ];
      })
      (lib.mkIf (cfg.lokiBearerTokenFile != null) {
        LoadCredential = [ "loki-bearer-token:${cfg.lokiBearerTokenFile}" ];
      })
    ];
  };
}
