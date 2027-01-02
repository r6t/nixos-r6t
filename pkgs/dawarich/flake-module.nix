{
  perSystem = { pkgs, ... }: {
    packages.dawarich = pkgs.callPackage ./package.nix { };
  };
}
