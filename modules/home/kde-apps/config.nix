{ lib, config, pkgs, userConfig, ... }:
let
  cfg = config.mine.home.kde-apps;
  palette = import ../../lib/palette.nix;

  # Python interpreter with the dbus-python + GLib bindings needed by the SNI daemon.
  python = pkgs.python3.withPackages (ps: [
    ps.dbus-python # pure D-Bus bindings (no GUI toolkit)
    ps.pygobject3 # GLib.MainLoop via gi.repository.GLib
  ]);

  # Generic SNI tray daemon used by llama.cpp and host-defined systemd units.
  systemdServiceTrayScript = pkgs.writeTextFile {
    name = "systemd-service-tray";
    text = builtins.readFile ./systemd-service-tray.py;
    executable = true;
    destination = "/bin/systemd-service-tray";
  };

  trayItems =
    (lib.optionalAttrs cfg.llamaCppLauncher {
      llama-cpp = {
        unit = "llama-cpp.service";
        scope = "system";
        title = "LLaMA Server";
        iconPrefix = "llama-cpp-tray";
      };
    })
    // cfg.systemdServiceTrayItems;
in
{
  config = lib.mkMerge [
    {
      home-manager.users.${userConfig.username} = {
        home = {
          file.".local/share/color-schemes/Oxocarbon.colors".source = ./Oxocarbon.colors;
          packages = with pkgs; [
            arj # Krusader support
            dpkg # Krusader support
            findutils # Krusader support
            lhasa # Krusader support
            kdiff3 # KDE utility
            krename # KDE utility
            krusader # KDE file manager
            kdePackages.breeze # KDE Breeze theme
            kdePackages.breeze-gtk # KDE Breeze theme
            kdePackages.breeze-icons # KDE app icons
            kdePackages.elisa # KDE music player
            kdePackages.filelight # KDE disk utilization visualizer
            kdePackages.gwenview # KDE image viewer
            kdePackages.kalk # KDE Calculator, Kcalc alternative
            kdePackages.kdeconnect-kde # KDE Connect phone pairing
            kdePackages.kdialog # KDE app support
            kdePackages.kget # Krusader support
            kdePackages.kio-extras # KDE support
            kdePackages.polkit-kde-agent-1 # KDE privlege escalation helper
            kdePackages.qtwayland # KDE app support + https://wiki.hyprland.org/hyprland-wiki/pages/Nvidia/
            rar # Krusader support
          ];
          # Note: maliit on-screen keyboard packages (maliit-framework, maliit-keyboard)
          # are installed system-wide by mine.kde.tablet — not here. The kde-apps.tablet
          # option remains here for any future home-manager-side tablet tweaks.
        };



        programs = {
          elisa = {
            enable = true;
            appearance = {
              defaultFilesViewPath = "${userConfig.homeDirectory}/music/sync";
              defaultView = "allAlbums";
            };
            indexer = {
              ratingsStyle = "favourites";
            };
          };

          kate = {
            enable = true;
            editor = {
              brackets = {
                automaticallyAddClosing = true;
                flashMatching = true;
                highlightMatching = true;
              };
              font = {
                family = "Hack Nerd";
                pointSize = 12;
              };
              indent.width = 2;
              tabWidth = 4;
            };
            ui.colorScheme = "Breeze Dark";
          };

          okular = {
            general = {
              mouseMode = "Browse";
              obeyDrm = false;
              openFileInTabs = true;
              showScrollbars = true;
              smoothScrolling = true;
              viewContinuous = true;
              zoomMode = "autoFit";
            };
            performance = {
              enableTransparencyEffects = true;
              memoryUsage = "Greedy";
            };
          };

          plasma = {
            enable = true;
            overrideConfig = true;
            krunner = {
              activateWhenTypingOnDesktop = true;
              historyBehavior = "enableSuggestions"; # or disabled or enableAutoComplete
              position = "center";
              shortcuts.launch = "Meta";
            };

            workspace = {
              colorScheme = "Oxocarbon";
              theme = "breeze-dark";
              lookAndFeel = "org.kde.breezedark.desktop";
              wallpaper = "${pkgs.kdePackages.plasma-workspace-wallpapers}/share/wallpapers/Kay/contents/images_dark/5120x2880.png";
            };

            kscreenlocker = {
              appearance = {
                wallpaper = "${pkgs.kdePackages.plasma-workspace-wallpapers}/share/wallpapers/Kay/contents/images_dark/5120x2880.png";
              };
              passwordRequired = true;
              passwordRequiredDelay = 9;
            };

            panels = [
              {
                location = "bottom";
                height = 42;
                # Index reference: Plasma screen output 1 is screen 0 below.
                screen = 0;
                widgets = [
                  {
                    kickoff = {
                      sortAlphabetically = true;
                      icon = "nix-snowflake-white";
                    };
                  }
                  {
                    pager = { };
                  }
                  {
                    iconTasks = {
                      launchers = cfg.taskLaunchers;
                    };
                  }
                  "org.kde.plasma.marginsseparator"
                  {
                    systemTray.items = {
                      shown = [
                        "org.kde.plasma.battery"
                        "org.kde.plasma.bluetooth"
                        "org.kde.plasma.networkmanagement"
                        "org.kde.plasma.volume"
                        "org.kde.plasma.clipboard"
                        "org.kde.plasma.notifications"
                      ];
                      hidden = [
                      ];
                    };
                  }
                  {
                    digitalClock = {
                      calendar.firstDayOfWeek = "sunday";
                      time.format = "24h";
                    };
                  }
                ];
                # values: none, autohide, dodgewindows, normalpanel, windowsgobelow
                hiding = "dodgewindows";
              }
            ];

            # NOTE: PowerDevil blocks logind lid-switch handling and enforces sleep
            # policy here instead. Logind settings (hosts/*/configuration.nix) serve as
            # fallback. Keep both in sync.
            # Lid close always triggers s2idle suspend — no hibernate.
            # Low battery (<30%) + idle 5 min → hibernate (safety net).
            # Ctrl+Meta+L → explicit hibernate on demand.
            powerdevil = {
              AC = {
                autoSuspend.action = "nothing";
                powerButtonAction = "shutDown";
                turnOffDisplay.idleTimeout = 3600;
                whenSleepingEnter = "standby"; # stay in s2idle on AC for network availability
              };
              battery = {
                autoSuspend = {
                  action = "sleep";
                  idleTimeout = 600; # 10 min idle on battery → sleep
                };
                powerButtonAction = "sleep";
                turnOffDisplay.idleTimeout = 300;
                whenSleepingEnter = "standby"; # s2idle on battery — no hibernate
              };
              lowBattery = {
                autoSuspend = {
                  action = "hibernate";
                  idleTimeout = 300; # 300s idle at <30% battery → hibernate
                };
                powerButtonAction = "hibernate";
                turnOffDisplay.idleTimeout = 120;
                whenSleepingEnter = "standby"; # s2idle, no hibernate
              };
            };
            session = {
              general.askForConfirmationOnLogout = false;
              sessionRestore.restoreOpenApplicationsOnLogin = "startWithEmptySession";
            };
            spectacle = {
              shortcuts = {
                # Meta + Shift + 234 window monitor region, 567 window monitor region
                captureActiveWindow = [ "Meta+@" ];
                captureCurrentMonitor = [ "Meta+#" ];
                captureRectangularRegion = [ "Meta+$" ];
                launchWithoutCapturing = [ "Meta+!" ];
                recordRegion = [ "Meta+&" ];
                recordScreen = [ "Meta+^" ];
                recordWindow = [ "Meta+%" ];
              };
            };

            shortcuts = {
              "kmix"."decrease_microphone_volume" = "Microphone Volume Down";
              "kmix"."decrease_volume" = "Volume Down";
              "kmix"."decrease_volume_small" = "Shift+Volume Down";
              "kmix"."increase_microphone_volume" = "Microphone Volume Up";
              "kmix"."increase_volume" = "Volume Up";
              "kmix"."increase_volume_small" = "Shift+Volume Up";
              "kmix"."mic_mute" = [ "Microphone Mute" "Meta+Volume Mute,Microphone Mute" "Meta+Volume Mute,Mute Microphone" ];
              "kmix"."mute" = "Volume Mute";
              "ksmserver"."Halt Without Confirmation" = "none,,Shut Down Without Confirmation";
              "ksmserver"."Lock Session" = [ "Meta+L" "Screensaver,Meta+L" "Screensaver,Lock Session" ];
              "ksmserver"."Log Out" = "Ctrl+Alt+Del";
              "ksmserver"."Log Out Without Confirmation" = "none,,Log Out Without Confirmation";
              "ksmserver"."LogOut" = "none,,Log Out";
              "ksmserver"."Reboot" = "none,,Reboot";
              "ksmserver"."Reboot Without Confirmation" = "none,,Reboot Without Confirmation";
              "ksmserver"."Shut Down" = "none,,Shut Down";
              "kwin"."Activate Window Demanding Attention" = "Meta+Ctrl+A";
              "kwin"."Edit Tiles" = "Meta+Shift+T";
              "kwin"."Overview" = "Meta+W";
              "kwin"."Grid View" = "Meta+E";
              "kwin"."Show Desktop" = "none";
              "kwin"."Switch One Desktop Down" = "Meta+Ctrl+Down";
              "kwin"."Switch One Desktop Up" = "Meta+Ctrl+Up";
              "kwin"."Switch One Desktop to the Left" = "Meta+H";
              "kwin"."Switch One Desktop to the Right" = "Meta+Ctrl+Right";
              "kwin"."Switch Window Down" = "Meta+Alt+Down";
              "kwin"."Switch Window Left" = "Meta+Alt+Left";
              "kwin"."Switch Window Right" = "Meta+Alt+Right";
              "kwin"."Switch Window Up" = "Meta+Alt+Up";
              "kwin"."Walk Through Windows of Current Application (Reverse)" = "Alt+~";
              "kwin"."Walk Through Windows of Current Application" = "Alt+`";
              "kwin"."Walk Through Windows" = "Alt+Tab";
              "kwin"."Window Close" = "Alt+F4";
              "kwin"."Window Maximize" = "Meta+PgUp";
              "kwin"."Window Minimize" = "Meta+PgDown";
              "kwin"."Window One Desktop Down" = "Meta+Ctrl+Shift+Down";
              "kwin"."Window One Desktop Up" = "Meta+Ctrl+Shift+Up";
              "kwin"."Window One Desktop to the Left" = "Meta+Ctrl+Shift+Left";
              "kwin"."Window One Desktop to the Right" = "Meta+Ctrl+Shift+Right";
              "kwin"."Window Operations Menu" = "Alt+F3";
              "kwin"."Window Quick Tile Bottom" = "Meta+Down";
              "kwin"."Window Quick Tile Left" = "Meta+Left";
              "kwin"."Window Quick Tile Right" = "Meta+Right";
              "kwin"."Window Quick Tile Top" = "Meta+Up";
              "kwin"."Window to Next Screen" = "Meta+Shift+Right";
              "kwin"."Window to Previous Screen" = "Meta+Shift+Left";
              "mediacontrol"."mediavolumedown" = "none,,Media volume down";
              "mediacontrol"."mediavolumeup" = "none,,Media volume up";
              "mediacontrol"."nextmedia" = "Media Next";
              "mediacontrol"."pausemedia" = "Media Pause";
              "mediacontrol"."playmedia" = "none,,Play media playback";
              "mediacontrol"."playpausemedia" = "Media Play";
              "mediacontrol"."previousmedia" = "Media Previous";
              "mediacontrol"."stopmedia" = "Media Stop";
              "org_kde_powerdevil"."Decrease Keyboard Brightness" = "Keyboard Brightness Down";
              "org_kde_powerdevil"."Decrease Screen Brightness" = "Monitor Brightness Down";
              "org_kde_powerdevil"."Decrease Screen Brightness Small" = "Shift+Monitor Brightness Down";
              "org_kde_powerdevil"."Hibernate" = [ "Meta+Power" "Ctrl+Meta+L" ];
              "org_kde_powerdevil"."Increase Keyboard Brightness" = "Keyboard Brightness Up";
              "org_kde_powerdevil"."Increase Screen Brightness" = "Monitor Brightness Up";
              "org_kde_powerdevil"."Increase Screen Brightness Small" = "Shift+Monitor Brightness Up";
              "org_kde_powerdevil"."PowerDown" = "Power Down";
              "org_kde_powerdevil"."PowerOff" = "Power Off";
              "org_kde_powerdevil"."Sleep" = "Sleep";
              "org_kde_powerdevil"."Toggle Keyboard Backlight" = "Keyboard Light On/Off";
              "org_kde_powerdevil"."Turn Off Screen" = [ ];
              "org_kde_powerdevil"."powerProfile" = [ "Battery" "Meta+B,Battery" "Meta+B,Switch Power Profile" ];
              "plasmashell"."activate application launcher" = [ "Alt+F1,Activate Application Launcher" ];
              "plasmashell"."activate task manager entry 1" = "Meta+1";
              "plasmashell"."activate task manager entry 2" = "Meta+2";
              "plasmashell"."activate task manager entry 3" = "Meta+3";
              "plasmashell"."activate task manager entry 4" = "Meta+4";
              "plasmashell"."activate task manager entry 5" = "Meta+5";
              "plasmashell"."activate task manager entry 6" = "Meta+6";
              "plasmashell"."activate task manager entry 7" = "Meta+7";
              "plasmashell"."activate task manager entry 8" = "Meta+8";
              "plasmashell"."activate task manager entry 9" = "Meta+9";
              "plasmashell"."activate task manager entry 10" = "Meta+0";
              "plasmashell"."clear-history" = "none,,Clear Clipboard History";
              "plasmashell"."clipboard_action" = "Meta+Ctrl+X";
              "plasmashell"."cycle-panels" = "Meta+Alt+P";
              "plasmashell"."manage activities" = "none";
              "plasmashell"."stop current activity" = "none";
              "services/org.kde.kscreen.desktop"."ShowOSD" = "Meta+D";
            };
            configFile = {
              # global plasma settings
              "baloofilerc"."General"."dbVersion" = 2;
              "baloofilerc"."General"."exclude filters" = "*~,*.part,*.o,*.la,*.lo,*.loT,*.moc,moc_*.cpp,qrc_*.cpp,ui_*.h,cmake_install.cmake,CMakeCache.txt,CTestTestfile.cmake,libtool,config.status,confdefs.h,autom4te,conftest,confstat,Makefile.am,*.gcode,.ninja_deps,.ninja_log,build.ninja,*.csproj,*.m4,*.rej,*.gmo,*.pc,*.omf,*.aux,*.tmp,*.po,*.vm*,*.nvram,*.rcore,*.swp,*.swap,lzo,litmain.sh,*.orig,.histfile.*,.xsession-errors*,*.map,*.so,*.a,*.db,*.qrc,*.ini,*.init,*.img,*.vdi,*.vbox*,vbox.log,*.qcow2,*.vmdk,*.vhd,*.vhdx,*.sql,*.sql.gz,*.ytdl,*.tfstate*,*.class,*.pyc,*.pyo,*.elc,*.qmlc,*.jsc,*.fastq,*.fq,*.gb,*.fasta,*.fna,*.gbff,*.faa,po,CVS,.svn,.git,_darcs,.bzr,.hg,CMakeFiles,CMakeTmp,CMakeTmpQmake,.moc,.obj,.pch,.uic,.npm,.yarn,.yarn-cache,__pycache__,node_modules,node_packages,nbproject,.terraform,.venv,venv,core-dumps,lost+found";
              "baloofilerc"."General"."exclude filters version" = 9;
              "bluedevilglobalrc"."Global"."launchState" = "remember";
              # Touchpad settings are host-specific (device IDs vary by hardware).
              # Configured per-host via programs.plasma.input.touchpads in hosts/*/configuration.nix.
              "kded5rc"."Module-browserintegrationreminder"."autoload" = false;
              "kded5rc"."Module-device_automounter"."autoload" = false;
              "kdeglobals"."DirSelect Dialog"."DirSelectDialog Size" = "640,480";
              "kdeglobals"."General"."AccentColor" = palette.rgb.lightblue; # oxocarbon lightblue
              "kdeglobals"."General"."LastUsedCustomAccentColor" = palette.rgb.lightblue;
              "kdeglobals"."General"."TerminalApplication" = "alacritty";
              "kdeglobals"."General"."TerminalService" = "Alacritty.desktop";
              "kdeglobals"."KDE"."widgetStyle" = "BreezeDark";
              "kwinrc"."Plugins"."krohnkiteEnabled" = true;
              "kwinrc"."Desktops"."Number" = 2;
              "kwinrc"."Desktops"."Rows" = 1;
              "kwinrc"."NightColor"."Active" = true;
              "kwinrc"."NightColor"."LatitudeFixed" = 43.969;
              "kwinrc"."NightColor"."LongitudeFixed" = "-121.127";
              "kwinrc"."NightColor"."Mode" = "Location";
              "kwinrc"."WindowActions"."Wheel" = "changeOpacity";
              "kwinrc"."Windows"."DelayFocusInterval" = 0;
              "kwinrc"."Windows"."FocusPolicy" = "FocusFollowsMouse";
              "kwinrc"."Windows"."RollOverDesktops" = true;
              "kwinrc"."Xwayland"."Scale" = cfg.xwaylandScale;
              "plasma-localerc"."Formats"."LANG" = "en_US.UTF-8";
            };
            windows.allowWindowsToRememberPositions = true;
          };
        };
      };
    }

    # SNI tray daemons run alongside KDE and control authorized system units.
    (lib.mkIf (trayItems != { }) {
      home-manager.users.${userConfig.username} = {
        home.packages = [ systemdServiceTrayScript ];

        home.file = lib.mkIf cfg.llamaCppLauncher {
          ".local/share/icons/hicolor/scalable/apps/llama-cpp-tray.svg".source =
            ./llama-cpp-tray-inactive.svg;
          ".local/share/icons/hicolor/scalable/apps/llama-cpp-tray-active.svg".source =
            ./llama-cpp-tray-active.svg;
          ".local/share/icons/hicolor/scalable/apps/llama-cpp-tray-attention.svg".source =
            ./llama-cpp-tray-attention.svg;
        };

        systemd.user.services = lib.mapAttrs'
          (name: item:
            lib.nameValuePair "${name}-tray" {
              Unit = {
                Description = "${item.title} system-tray SNI daemon";
                After = [ "graphical-session.target" "plasma-plasmashell.service" ];
                Requires = [ "graphical-session.target" ];
                PartOf = [ "graphical-session.target" ];
              };
              Service = {
                Type = "simple";
                ExecStart = lib.escapeShellArgs [
                  "${python}/bin/python3"
                  "${systemdServiceTrayScript}/bin/systemd-service-tray"
                  "--id"
                  name
                  "--unit"
                  item.unit
                  "--scope"
                  item.scope
                  "--title"
                  item.title
                  "--icon-prefix"
                  item.iconPrefix
                ];
                Restart = "on-failure";
                RestartSec = "3s";
                ExecStartPre = "${pkgs.coreutils}/bin/sleep 3";
              };
              Install.WantedBy = [ "graphical-session.target" ];
            })
          trayItems;
      };
    })
  ];
}
