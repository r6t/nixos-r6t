{ lib, pkgs, ... }:

{
  options.mine.home.darktable = {
    enable = lib.mkEnableOption "darktable";

    package = lib.mkPackageOption pkgs "darktable" { };

    enableRusticl = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Enable Mesa Rusticl OpenCL support for darktable.";
    };

    enableRocmOpenCL = lib.mkEnableOption "AMD ROCm OpenCL support for darktable";
  };
}
