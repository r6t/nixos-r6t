{ inputs, lib, config, ... }:

{
  nix = {
    # This will add each flake input as a registry.
    # To make nix3 commands consistent with your flake.
    registry = lib.mapAttrs (_: flake: { inherit flake; })
      (lib.filterAttrs (_: lib.isType "flake") inputs);

    # NixOS garbage collection
    gc = {
      automatic = true;
      dates = "monthly";
      options = "--delete-older-than 60d";
    };

    settings = {
      auto-optimise-store = true;
      download-buffer-size = 524288000;
      experimental-features = [ "nix-command" "flakes" "cgroups" ];
      max-jobs = 1; # troubleshooting. been using 16
      # Make legacy Nix commands use the generated paths for flake inputs.
      nix-path = [ "/etc/nix/path" ];
    };
  };

  environment.etc = lib.mapAttrs'
    (name: value: {
      name = "nix/path/${name}";
      value.source = value.flake;
    })
    config.nix.registry;
}
