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
      default = { };
      example = { "OM-1MarkII" = "OM-1MarkII"; };
      description = ''
        Optional EXIF model to subdirectory overrides, rendered to
        ~/.config/pimp/cameras.tsv. By default the destination subdirectory is
        named exactly like the EXIF model (e.g. OM-1MarkII), so camera folders
        match the body string and no mapping is needed.
      '';
    };
  };
}
