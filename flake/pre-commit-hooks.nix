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
    # Vendored third-party HA integrations (appdaemons repo:
    # hass-config/custom_components/) must stay byte-identical to upstream
    # releases; the python formatters/linter would rewrite them.
    black = {
      enable = true;
      excludes = [ "^hass-config/custom_components/" ];
    };
    isort = {
      enable = true;
      excludes = [ "^hass-config/custom_components/" ];
    };
    pylint = {
      enable = true;
      excludes = [ "^hass-config/custom_components/" ];
    };
    check-added-large-files.enable = true;
    check-case-conflicts.enable = true;
    check-json.enable = true;
    check-merge-conflicts.enable = true;
    check-shebang-scripts-are-executable = {
      enable = true;
      # Vendored integrations can ship modules with a shebang but no exec bit
      # (gtfs2's requests_testadapter.py does); keep them upstream-identical.
      excludes = [ "^hass-config/custom_components/" ];
    };
    check-symlinks.enable = true;
    check-yaml = {
      enable = true;
      args = [ "--unsafe" ];
    };
    detect-private-keys.enable = true;
    end-of-file-fixer = {
      enable = true;
      excludes = [
        ".*\\.(diff|patch|svg)$"
        "^hass-config/custom_components/"
      ];
    };
    fix-byte-order-marker.enable = true;
    mixed-line-endings = {
      enable = true;
      excludes = [ "^hass-config/custom_components/" ];
    };
    eslint.enable = true;
    trim-trailing-whitespace = {
      enable = true;
      excludes = [
        ".*\\.(diff|md|patch|svg)$"
        "^hass-config/custom_components/"
      ];
    };
  } // boundaryHook // extraHooks;
in
inputs.pre-commit-hooks.lib.${system}.run {
  inherit src hooks;
}
