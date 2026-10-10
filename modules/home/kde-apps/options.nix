{ lib, ... }:

{
  options.mine.home.kde-apps = {
    enable = lib.mkEnableOption "enable plasma-manager and misc KDE software in home-manager";
    tablet = lib.mkEnableOption "tablet/touchscreen support (on-screen keyboard, touch-friendly input)";
    xwaylandScale = lib.mkOption {
      type = lib.types.number;
      default = 2;
      description = "Xwayland HiDPI scale factor (kwinrc Xwayland.Scale). Default 2 for 4K displays; set to 1.5 for 1600p displays.";
    };
    taskLaunchers = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "applications:org.kde.krusader.desktop"
        "applications:Alacritty.desktop"
        "applications:firefox.desktop"
        "applications:md.obsidian.Obsidian.desktop"
        "applications:me.proton.Mail.desktop"
      ];
      description = "Application launchers pinned to the KDE icon task manager";
    };
    llamaCppLauncher = lib.mkEnableOption ''
      Run a StatusNotifierItem (SNI) tray daemon for the llama-cpp systemd service.
      Appears in the KDE system tray alongside wifi/bluetooth/volume. Left-click
      toggles the service; icon and tooltip reflect live service state.
      Requires the llama-cpp host config (polkit rule for wheel group).
    '';
    systemdServiceTrayItems = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          unit = lib.mkOption {
            type = lib.types.str;
            description = "Systemd unit toggled by this tray item.";
          };
          scope = lib.mkOption {
            type = lib.types.enum [ "system" "user" ];
            default = "system";
            description = "Systemd manager that owns the unit.";
          };
          title = lib.mkOption {
            type = lib.types.str;
            description = "Human-readable tray title and tooltip label.";
          };
          iconPrefix = lib.mkOption {
            type = lib.types.str;
            description = ''
              Freedesktop icon prefix. The inactive icon uses this name; active
              and transition icons append -active and -attention.
            '';
          };
        };
      });
      default = { };
      description = ''
        StatusNotifierItem tray controls for systemd system or user units. The
        calling host must install the named icons. System-scope items also need
        authorization for the desktop user to manage the unit through polkit.
      '';
    };
  };
}
