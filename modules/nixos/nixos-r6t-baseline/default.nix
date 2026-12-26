{ lib, config, pkgs, ... }:

let
  commonPackages = import ../../lib/common-packages.nix pkgs;
in
{
  # Legacy compatibility module; new hosts should import r6t-base instead.
  imports = [ ./options.nix ];

  config = lib.mkIf config.mine.nixos-r6t-baseline.enable {

    services.fail2ban = {
      enable = true;
      maxretry = 5;
      bantime = "1h";
    };

    programs.fish.enable = true;

    environment.shells = with pkgs; [ fish ];

    environment.systemPackages = commonPackages ++ (with pkgs; [
      bat
      cryptsetup
      ffmpeg
      home-manager
      inetutils
      python314
      sops
      tmux
      wireguard-tools
    ]);
  };
}
