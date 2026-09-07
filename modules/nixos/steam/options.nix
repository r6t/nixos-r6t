{ lib, ... }:

{
  options.mine.steam = {
    enable = lib.mkEnableOption "enable nixos gaming with moonlight client and sandboxed steam";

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
