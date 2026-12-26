{ lib, config, pkgs, ... }:

let
  cfg = config.mine.stable-diffusion-cpp;
in
{
  # conflicts = llama-cpp: they share 16 GiB VRAM; starting sd-server stops
  # the LLM, and stopping sd-server lets it restart.
  systemd.services.stable-diffusion-cpp = {
    description = "stable-diffusion.cpp image generation server (sd-server)";
    after = [ "network.target" ];
    wantedBy = lib.mkIf cfg.autoStart [ "multi-user.target" ];

    conflicts = [ "llama-cpp.service" ];

    serviceConfig = {
      Type = "simple";
      Restart = "on-failure";
      RestartSec = "10s";

      StateDirectory = "stable-diffusion-cpp";
      CacheDirectory = "stable-diffusion-cpp";
      WorkingDirectory = "/var/lib/stable-diffusion-cpp";

      ExecStart =
        let
          pkg = if cfg.cuda then pkgs.stable-diffusion-cpp-cuda else pkgs.stable-diffusion-cpp;
          args =
            [ "--listen-ip" cfg.host "--listen-port" (toString cfg.port) ]
            ++ lib.optionals (cfg.modelFile != null) [ "--model" cfg.modelFile ]
            ++ lib.optionals (cfg.modelsDir != null) [ "--lora-model-dir" cfg.modelsDir ]
            ++ cfg.extraFlags;
        in
        "${pkg}/bin/sd-server ${lib.escapeShellArgs args}";

      # GPU access (CUDA requires /dev/nvidia* and /dev/dri/renderD*)
      PrivateDevices = false;

      # CUDA PTX JIT requires W+X memory pages
      MemoryDenyWriteExecute = lib.mkIf cfg.cuda false;

      # Allow GPU device access for DynamicUser
      SupplementaryGroups = lib.mkIf cfg.cuda [ "render" "video" ];

      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [ "/var/lib/stable-diffusion-cpp" "/var/cache/stable-diffusion-cpp" ];
    };
  };
}
