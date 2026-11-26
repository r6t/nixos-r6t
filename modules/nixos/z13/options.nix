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

    tablet = {
      enable = lib.mkEnableOption ''
        Z13 tablet posture support: a virtual tablet-mode switch (the GZ302
        firmware advertises SW_TABLET_MODE but never emits it), per-posture
        display scale, posture-gated on-screen keyboard, and two-finger
        touchscreen scrolling with hold-to-right-click.

        Requires a one-time KScreen setting for auto-rotate: Quick Settings ->
        Auto-rotate -> right-click -> "Rotate only in tablet mode".
      '';

      eDPOutput = lib.mkOption {
        type = lib.types.str;
        default = "eDP-1";
        description = "Internal panel output name as seen by KScreen.";
      };

      tabletScale = lib.mkOption {
        type = lib.types.str;
        default = "1.75";
        description = "Panel scale applied in tablet posture.";
      };

      laptopScale = lib.mkOption {
        type = lib.types.str;
        default = "1.5";
        description = "Panel scale applied in laptop and desktop postures.";
      };

      touchScroll = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Two-finger touchscreen scrolling and hold-to-right-click.";
      };
    };
  };
}
