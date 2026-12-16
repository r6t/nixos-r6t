{ lib, config, pkgs, ... }:
{
  config = {
    environment.systemPackages = with pkgs;
      [
        aha
        clinfo
        mesa-demos
        vulkan-tools
        wayland-utils
        wl-clipboard
      ]
      ++ lib.optionals config.mine.kde.tablet [
        kdePackages.plasma-keyboard # Wayland on-screen keyboard for Plasma
      ];
    environment.plasma6.excludePackages = with pkgs.kdePackages; [
      dolphin
      dolphin-plugins
    ];
    programs.dconf.enable = true;
    services = {
      desktopManager.plasma6 = {
        enable = true;
      };
      displayManager = {
        defaultSession = "plasma";
        sddm = {
          enable = true;
          wayland.enable = true;
        };
      };
      # Night light (DarkLight mode) fetches its location through geoclue. KDE's
      # requester has no .desktop file for the demo agent to prompt on, so allow
      # all clients unprompted instead (single-user hosts).
      geoclue2 = {
        enable = true;
        enableDemoAgent = false;
        whitelistedAgents = [ ];
      };
      xserver = {
        enable = true;
        xkb = {
          layout = "us";
          variant = "";
        };
      };
    };
  };
}
