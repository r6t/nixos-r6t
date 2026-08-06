{ lib, config, pkgs, ... }:

{
  imports = [ ./options.nix ];

  config = lib.mkIf config.mine.z13.enable (
    import ./config.nix { inherit lib config pkgs; }
  );
}
