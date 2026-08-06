{ inputs, ... }:

let
  inherit (import ./common.nix) linuxSystem;
  pkgs = import inputs.nixpkgs { system = linuxSystem; };
  mkPreCommitCheck = import ./pre-commit-hooks.nix;
in
{
  flake.checks.${linuxSystem} = {
    pre-commit-check = mkPreCommitCheck {
      inherit inputs pkgs;
      system = linuxSystem;
      src = ../.;
    };
  };
}
