{ lib, config, ... }:

let
  cfg = config.mine.open-webui;
in
{
  services.open-webui = {
    enable = true;
    inherit (cfg) host port;
    stateDir = "/var/lib/open-webui"; # open-webui nixpkgs default
    inherit (cfg) environmentFile;
    environment =
      {
        ANONYMIZED_TELEMETRY = "False";
        DO_NOT_TRACK = "True";
        SCARF_NO_ANALYTICS = "True";
        WEBUI_AUTH = "True";
      }
      // lib.optionalAttrs (cfg.ollamaUrl != "") {
        OLLAMA_API_BASE_URL = cfg.ollamaUrl;
      }
      // lib.optionalAttrs (cfg.openaiApiUrls != [ ]) {
        OPENAI_API_BASE_URLS = lib.concatStringsSep ";" cfg.openaiApiUrls;
        # Keys only when no environmentFile: systemd applies Environment=
        # after EnvironmentFile=, so a placeholder here would win.
      }
      // lib.optionalAttrs (cfg.openaiApiUrls != [ ] && cfg.openaiApiKeys != [ ] && cfg.environmentFile == null) {
        OPENAI_API_KEYS = lib.concatStringsSep ";" cfg.openaiApiKeys;
      }
      // lib.optionalAttrs (cfg.imageGenerationUrl != "") {
        # sd-server (stable-diffusion.cpp) exposes the /sdapi/v1/ API that
        # open-webui's AUTOMATIC1111 engine speaks.
        IMAGE_GENERATION_ENGINE = "automatic1111";
        AUTOMATIC1111_BASE_URL = cfg.imageGenerationUrl;
        ENABLE_IMAGE_GENERATION = "True";
      };
  };
}
