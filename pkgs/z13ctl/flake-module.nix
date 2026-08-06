{
  perSystem = { pkgs, ... }: {
    packages = pkgs.lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
      z13ctl = pkgs.callPackage ./package.nix { };
    };
  };
}
