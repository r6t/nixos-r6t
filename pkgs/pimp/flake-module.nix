{
  perSystem = { pkgs, ... }: {
    packages.pimp = pkgs.callPackage ./package.nix { };
  };
}
