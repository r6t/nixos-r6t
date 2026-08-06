{ lib, pkgs, ... }:

{
  options.mine.z13 = {
    enable = lib.mkEnableOption "ASUS ROG Flow Z13 support";

    z13ctl.package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../../../pkgs/z13ctl/package.nix { };
      defaultText = lib.literalExpression "pkgs.callPackage ../../../pkgs/z13ctl/package.nix { }";
      description = "z13ctl package to install for CLI-based Flow Z13 control.";
    };

    z13ctl.permissions = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Whether to grant group access to the HID and sysfs nodes used by
          z13ctl. This declaratively replaces running `sudo z13ctl setup`.
        '';
      };

      group = lib.mkOption {
        type = lib.types.str;
        default = "users";
        description = "Group granted access to z13ctl-controlled device and sysfs nodes.";
      };
    };
  };
}
