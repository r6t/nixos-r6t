{ lib, config, pkgs, userConfig, ... }:

let
  cfg = config.mine.home.darktable;
in

{
  config = lib.mkMerge [
    {
      assertions = [{
        assertion = !(cfg.enableRusticl && cfg.enableRocmOpenCL);
        message = "Select only one darktable OpenCL driver (Rusticl or ROCm).";
      }];

      home-manager.users.${userConfig.username}.home.packages = [
        cfg.package
        pkgs.sqlite-interactive # darktable database maintenance
      ] ++ lib.optional (cfg.enableRusticl || cfg.enableRocmOpenCL) pkgs.clinfo;
    }

    (lib.mkIf (cfg.enableRusticl || cfg.enableRocmOpenCL) {
      hardware.graphics = {
        enable = true;
        extraPackages = if cfg.enableRusticl then [ pkgs.mesa.opencl ] else [ pkgs.rocmPackages.clr.icd ];
      };

      environment.variables.RUSTICL_ENABLE = lib.mkIf cfg.enableRusticl "radeonsi";
    })
  ];
}
