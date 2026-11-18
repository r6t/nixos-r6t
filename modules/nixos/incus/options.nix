{ lib, ... }:

{
  options.mine.incus = {
    enable = lib.mkEnableOption "virtualization.incus module";

    journalRelay = {
      enable = lib.mkEnableOption "a bounded loopback receiver for Incus guest journals";

      maxUse = lib.mkOption {
        type = lib.types.str;
        default = "1G";
        description = "Maximum disk usage of received guest journals.";
      };

      keepFree = lib.mkOption {
        type = lib.types.str;
        default = "10G";
        description = "Free-space reserve for received guest journals.";
      };
    };

    profileDir = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Path to directory containing incus profile YAML files.
        Each .yaml file becomes an incus profile (filename without extension = profile name).
        Profiles are enforced on every nixos-rebuild — local changes are always overwritten.
      '';
    };

    profileSource = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Nix source directory corresponding to profileDir. Its content is used
        to restart profile synchronization when the declarative profiles change.
      '';
    };

    instanceProfiles = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = { };
      example = {
        app = [ "log-relay" "app" ];
      };
      description = ''
        Exact ordered profile list for each managed Incus instance. Existing
        instances are reconciled on every profile sync; absent instances are
        skipped so they can be declared before their initial launch.
      '';
    };

    pruneRetiredProfiles = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Delete live incus profiles that no longer have a matching YAML file in profileDir.
        The built-in default profile is never deleted.
      '';
    };
  };
}
