{ lib, config, userConfig, isNixOS ? true, ... }:

let
  cfg = config.mine.home.pimp;
  wrapHome = import ../../lib/mkPortableHomeConfig.nix { inherit isNixOS userConfig; };
  mapLines = lib.concatStringsSep "\n"
    (lib.mapAttrsToList (model: dir: "${model}\t${dir}") cfg.cameras);
in
{
  imports = [ ./options.nix ];

  config = lib.mkIf cfg.enable (wrapHome {
    home = {
      packages = [ cfg.package ];

      file.".config/pimp/cameras.tsv".text = mapLines + "\n";

      sessionVariables.PIMP_CAMERAS_ROOT = cfg.camerasRoot;
    };
  });
}
