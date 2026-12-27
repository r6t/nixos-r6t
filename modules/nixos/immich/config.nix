{ lib, config, ... }:

let
  cfg = config.mine.immich;
  immichPort = 2283;
in
{
  systemd.tmpfiles.rules = [
    "d /etc/immich 0750 root root -"
    "d /var/cache/immich 0755 immich immich -"
    "d /var/lib/immich/cache 0755 immich immich -"
    "d /var/cache/huggingface 0755 immich immich -"
    "d /var/cache/huggingface/hub 0755 immich immich -"
    "d /home/immich/.cache 0755 immich immich -"
    "d /home/immich/.cache/huggingface 0755 immich immich -"
    "d /var/empty/.cache 0755 immich immich -"
    "d /var/empty/.cache/matplotlib 0755 immich immich -"
  ];

  users.users.immich.extraGroups = [ "video" "render" ];
  services.immich = {
    enable = true;
    host = "0.0.0.0";
    port = immichPort;
    accelerationDevices = null;
    environment = {
      AUTHENTICATION_PASSWORD_ENABLED = if cfg.oidcIssuerUrl == null then "true" else "false";
    } // lib.optionalAttrs (cfg.oidcIssuerUrl != null) {
      AUTHENTICATION_OIDC_ENABLED = "true";
      AUTHENTICATION_OIDC_ISSUER_URL = cfg.oidcIssuerUrl;
      AUTHENTICATION_OIDC_AUTO_REGISTER = "true";
      AUTHENTICATION_OIDC_BUTTON_TEXT = "Login with Pocket ID";
    };
    machine-learning = {
      environment = {
        MACHINE_LEARNING_DEVICE_IDS = "0";
        MACHINE_LEARNING_ACCELERATION = "cpu";
        MACHINE_LEARNING_MODEL_TTL = "300";
        MPLCONFIGDIR = "/var/cache/immich";
        HF_HOME = "/var/cache/immich";
      };
    };
  };
}
