{ lib, userConfig, ... }:

{
  options.mine.home.fish = {
    enable = lib.mkEnableOption "enable fish in home-manager";

    flakePath = lib.mkOption {
      type = lib.types.str;
      default = "${userConfig.homeDirectory}/git/nixos/nixos-r6t";
      description = "Default flake path used by fish helpers such as nd and nrs.";
    };

    updateInputsBeforeRebuild = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Deprecated: nrs no longer updates locks. Update and commit pins separately.";
    };

    workingTreeInputs = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "Local input checkouts used only by nrs --working-tree; committed mode uses the committed lockfile.";
    };

    hostLabel = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "c1";
      description = ''
        Fixed host label for the prompt. Empty means first + last character of
        `hostname`, computed at runtime. Set it where several hosts' names
        shorten to the same two characters.
      '';
    };
  };
}
