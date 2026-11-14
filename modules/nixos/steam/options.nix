{ lib, ... }:

{
  options.mine.steam = {
    enable = lib.mkEnableOption "enable nixos gaming with moonlight client and sandboxed steam";

    sandboxDir = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = ''
        Directory used as the bubblewrap home. Defaults to
        `~/steam-sandbox`. Point this at a dedicated store (e.g. a LUKS
        mount) to keep game state off the root filesystem.
      '';
    };

    profileLauncher = {
      enable = lib.mkEnableOption "Steam game launcher profiles";

      driPrime = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "1002:7550!";
        description = "Mesa DRI_PRIME selector exported by the Steam profile launcher";
      };
    };
  };
}
