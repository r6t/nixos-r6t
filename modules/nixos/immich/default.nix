{ lib, config, ... }:

{
  imports = [ ./options.nix ];

  config = lib.mkIf config.mine.immich.enable (
    import ./config.nix { inherit lib config; }
  );
}
