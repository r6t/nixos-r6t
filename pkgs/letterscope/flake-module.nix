{ inputs, ... }:

{
  perSystem = { pkgs, ... }: {
    packages = pkgs.lib.optionalAttrs (pkgs.stdenv.hostPlatform.system == "x86_64-linux") {
      letterscope = inputs.letterscope.packages.${pkgs.stdenv.hostPlatform.system}.letterscope;
    };
  };
}
