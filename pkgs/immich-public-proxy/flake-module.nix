{
  perSystem = { pkgs, ... }: {
    packages.immich-public-proxy = pkgs.callPackage ./package.nix { };
  };
}
