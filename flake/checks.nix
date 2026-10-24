{ inputs, ... }:

let
  inherit (import ./common.nix) linuxSystem;
  pkgs = import inputs.nixpkgs { system = linuxSystem; };
  mkPreCommitCheck = import ./pre-commit-hooks.nix;
in
{
  flake.checks.${linuxSystem} = {
    immich-sharing-tests = pkgs.runCommand "immich-sharing-tests" { nativeBuildInputs = [ pkgs.python3 pkgs.nodejs ]; } ''
      python3 -B -m unittest discover -s ${../modules/nixos/immich-public-proxy} -p 'test_*.py'
      node --test ${../pkgs/immich-public-proxy}/redact.test.cjs
      touch "$out"
    '';
    network-accounting-tests = pkgs.runCommand "network-accounting-tests" { nativeBuildInputs = [ pkgs.python3 ]; } ''
      python3 -B -m unittest discover -s ${../modules/nixos/network-accounting} -p 'test_*.py'
      python3 -B -m unittest discover -s ${../modules/nixos/tailscale} -p 'test_*.py'
      touch "$out"
    '';
    pre-commit-check = mkPreCommitCheck {
      inherit inputs pkgs;
      system = linuxSystem;
      src = ../.;
    };
  };
}
