{ inputs
, pkgs
, system
, src
, privateBoundary ? null
, extraHooks ? { }
,
}:

let
  boundaryHook = if privateBoundary == null then { } else {
    private-boundary-check = {
      enable = true;
      name = "private boundary check";
      entry = "${pkgs.python3}/bin/python3 ${../scripts/check-private-boundary.py} --root ${privateBoundary.root} --patterns ${privateBoundary.patternsFile}";
      pass_filenames = false;
    };
  };

  hooks = {
    actionlint.enable = true;
    nixpkgs-fmt.enable = true;
    statix = {
      enable = true;
      settings.ignore = [ "*hardware-configuration.nix" ];
    };
    deadnix = {
      enable = true;
      excludes = [ ".*hardware-configuration\\.nix$" ];
    };
    prettier.enable = true;
    black.enable = true;
    check-added-large-files.enable = true;
    check-case-conflicts.enable = true;
    check-json.enable = true;
    check-merge-conflicts.enable = true;
    check-shebang-scripts-are-executable.enable = true;
    check-symlinks.enable = true;
    check-yaml = {
      enable = true;
      args = [ "--unsafe" ];
    };
    detect-private-keys.enable = true;
    end-of-file-fixer = {
      enable = true;
      excludes = [ ".*\\.(diff|patch|svg)$" ];
    };
    fix-byte-order-marker.enable = true;
    isort.enable = true;
    mixed-line-endings.enable = true;
    eslint.enable = true;
    pylint.enable = true;
    trim-trailing-whitespace = {
      enable = true;
      excludes = [ ".*\\.(diff|md|patch|svg)$" ];
    };
  } // boundaryHook // extraHooks;
in
inputs.pre-commit-hooks.lib.${system}.run {
  inherit src hooks;
}
