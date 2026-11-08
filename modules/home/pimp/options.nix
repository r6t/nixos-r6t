{ lib, pkgs, ... }:

{
  options.mine.home.pimp = {
    enable = lib.mkEnableOption "pimp photo import helper";

    package = lib.mkPackageOption pkgs "pimp" { };

    camerasRoot = lib.mkOption {
      type = lib.types.str;
      description = "Root containing one subdirectory per camera. Required.";
    };

    cameras = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = {
        "OM-1" = "OM-1";
        "OM-1 Mark II" = "OM-1 mk2";
        "OM-5" = "OM-5";
        "OM-5 Mark II" = "OM-5";
      };
      description = "EXIF model to subdirectory mapping, rendered to ~/.config/pimp/cameras.tsv.";
    };
  };
}
