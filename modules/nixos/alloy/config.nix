{ lib, config, ... }:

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
      forward_to    = [loki.write.grafana_loki.receiver]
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
  legacyIncusJournalBlock = lib.optionalString (cfg.legacyIncusJournalPath != null) ''
    // Transitional input for guests whose current image predates the native
    // journal uploader. The collector skips guests once their uploader is active.
    local.file_match "incus_journals" {
      path_targets = [{
        __path__ = ${builtins.toJSON cfg.legacyIncusJournalPath},
      }]
    }

    loki.source.file "incus_containers" {
      targets    = local.file_match.incus_journals.targets
      forward_to = [loki.process.incus_json.receiver]
    }

    loki.process "incus_json" {
      forward_to = [loki.write.grafana_loki.receiver]

      stage.json {
        expressions = {
          host      = "_HOSTNAME",
          unit      = "_SYSTEMD_UNIT",
          transport = "_TRANSPORT",
          severity  = "PRIORITY",
          container = "CONTAINER_NAME",
          message   = "MESSAGE",
        }
      }

      stage.labels {
        values = {
          host      = "host",
          unit      = "unit",
          transport = "transport",
          severity  = "severity",
          container = "container",
        }
      }

      stage.label_drop {
        values = ["filename"]
      }

      stage.output {
        source = "message"
      }

      stage.static_labels {
        values = { source = "incus" }
      }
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
  + legacyIncusJournalBlock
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
