{ lib, config, pkgs, userConfig, ... }:

let
  cfg = config.mine.steam;
  steamProfileLauncher = pkgs.writeShellApplication {
    name = "steam-profile-launcher";
    runtimeInputs = with pkgs; [
      coreutils
      gamemode
      gamescope
      kdePackages.qttools # qdbus for KWin placement scripting
      mangohud
    ];
    text = ''
      set -euo pipefail

      usage() {
        cat <<'EOF'
      Usage: steam-profile-launcher [--dry-run] <profile> -- <steam command...>

      Profiles:
        native       GameMode + MangoHud, fullscreen display-native low-latency profile
        native-1920  GameMode + MangoHud, diagnostic fixed-width profile
        native-2560  GameMode + MangoHud, diagnostic fixed-width profile
        native-3840  GameMode + MangoHud, fixed 16:9 diagnostic profile
        gamescope-1920  Windowed Gamescope, fps limited by Gamescope, LD_PRELOAD workaround, no GameMode
        gamescope-2560  Windowed Gamescope, fps limited by Gamescope, LD_PRELOAD workaround, no GameMode
        gamescope-3840  Windowed Gamescope, fixed 16:9, fps limited by Gamescope, LD_PRELOAD workaround, no GameMode

      Resolution/FPS selection:
        native uses an external 3840x2160 preferred DRM mode when present, or 2560x1600 internal fallback.
        Connected external 16:9 DRM display present: WIDTHx9/16 @ 240 FPS
        Otherwise assume the usable screen is 16:10: WIDTHx10/16 @ 180 FPS
        3840 profiles are always 16:9 and skip external display detection.
        When native detects external 4K, it asks KWin to move Rocket League to the largest external output without changing KDE primary.

      Legacy aliases:
        native-competitive -> native
        native-16x10-1920x1200, native-16x9-1920x1080 -> native-1920
        gamescope-16x10-1920x1200, gamescope-16x9-1920x1080 -> gamescope-1920

      Prefer native profiles first. Gamescope profiles are for A/B testing or
      games that need resolution spoofing/upscaling.

      Steam launch option example:
        steam-profile-launcher native -- %command%
      EOF
      }

      mode_is_16x9() {
        local mode width height

        mode="$1"
        width="''${mode%x*}"
        height="''${mode#*x}"

        case "$mode" in
          [0-9]*x[0-9]*) ;;
          *) return 1 ;;
        esac

        case "$width$height" in
          ""|*[!0-9]*) return 1 ;;
        esac

        [ $((width * 9)) -eq $((height * 16)) ]
      }

      select_display_profile() {
        local target_width status_file connector_dir connector_name status mode_file mode

        target_width="$1"
        aspect="16:10"
        game_width="$target_width"
        game_height=$((target_width * 10 / 16))
        game_refresh=180
        display_reason="no connected external 16:9 DRM display preferred mode found"

        for status_file in /sys/class/drm/card*-*/status; do
          [ -e "$status_file" ] || continue

          IFS= read -r status < "$status_file" || continue
          [ "$status" = "connected" ] || continue

          connector_dir="''${status_file%/status}"
          connector_name="''${connector_dir##*/}"
          case "$connector_name" in
            *-eDP-*|*-LVDS-*|*-DSI-*) continue ;;
          esac

          mode_file="$connector_dir/modes"
          [ -r "$mode_file" ] || continue

          IFS= read -r mode < "$mode_file" || continue
          if mode_is_16x9 "$mode"; then
            aspect="16:9"
            game_width="$target_width"
            game_height=$((target_width * 9 / 16))
            game_refresh=240
            display_reason="connected external 16:9 DRM display $connector_name has preferred mode $mode"
            return
          fi
        done
      }

      select_fixed_16x9_profile() {
        local target_width

        target_width="$1"
        aspect="16:9"
        game_width="$target_width"
        game_height=$((target_width * 9 / 16))
        game_refresh=240
        display_reason="fixed 16:9 profile; external display detection skipped"
      }

      select_native_profile() {
        local status_file connector_dir connector_name status mode_file mode

        aspect="16:10"
        game_width=2560
        game_height=1600
        game_refresh=180
        display_reason="no connected external 3840x2160 DRM display preferred mode found; using internal native fallback"
        native_external_4k=0
        kwin_placement="unload external Rocket League placement helper"

        for status_file in /sys/class/drm/card*-*/status; do
          [ -e "$status_file" ] || continue

          IFS= read -r status < "$status_file" || continue
          [ "$status" = "connected" ] || continue

          connector_dir="''${status_file%/status}"
          connector_name="''${connector_dir##*/}"
          case "$connector_name" in
            *-eDP-*|*-LVDS-*|*-DSI-*) continue ;;
          esac

          mode_file="$connector_dir/modes"
          [ -r "$mode_file" ] || continue

          IFS= read -r mode < "$mode_file" || continue
          if [ "$mode" = "3840x2160" ]; then
            aspect="16:9"
            game_width=3840
            game_height=2160
            game_refresh=240
            native_external_4k=1
            kwin_placement="move Rocket League to largest external KWin output"
            display_reason="connected external 4K DRM display $connector_name has preferred mode $mode"
            return
          fi
        done
      }

      configure_kwin_native_placement() {
        local plugin_name script_path

        command -v qdbus >/dev/null 2>&1 || return

        plugin_name="steam-profile-launcher-native-placement"
        if [ "''${native_external_4k:-0}" -ne 1 ]; then
          qdbus org.kde.KWin /Scripting unloadScript "$plugin_name" >/dev/null 2>&1 || true
          return
        fi

        script_path="''${XDG_RUNTIME_DIR:-/tmp}/$plugin_name.js"
        cat > "$script_path" <<'EOF'
      function targetOutput() {
          var best = null;
          var bestArea = -1;

          for (var i = 0; i < workspace.screens.length; i++) {
              var output = workspace.screens[i];
              var name = String(output.name || "");

              if (name.indexOf("eDP") === 0 || name.indexOf("LVDS") === 0 || name.indexOf("DSI") === 0) {
                  continue;
              }

              var geometry = output.geometry;
              var width = Number(typeof geometry.width === "function" ? geometry.width() : geometry.width);
              var height = Number(typeof geometry.height === "function" ? geometry.height() : geometry.height);
              var area = width * height;
              if (!best || area > bestArea) {
                  best = output;
                  bestArea = area;
              }
          }

          return best;
      }

      function matchesRocketLeague(window) {
          var text = [
              window.resourceName,
              window.resourceClass,
              window.caption,
              window.desktopFileName,
          ].join(" ").toLowerCase();

          return text.indexOf("rocketleague") !== -1 || text.indexOf("rocket league") !== -1;
      }

      function place(window) {
          if (!window || !window.normalWindow || !matchesRocketLeague(window)) {
              return;
          }

          var output = targetOutput();
          if (!output) {
              return;
          }

          workspace.sendClientToScreen(window, output);
          if (window.fullScreenable) {
              window.fullScreen = true;
          }
      }

      function watch(window) {
          place(window);
          window.windowClassChanged.connect(function () {
              place(window);
          });
          window.fullScreenChanged.connect(function () {
              place(window);
          });
      }

      workspace.windowAdded.connect(function (window) {
          watch(window);
      });

      var windows = workspace.stackingOrder;
      for (var i = 0; i < windows.length; i++) {
          watch(windows[i]);
      }
      EOF

        qdbus org.kde.KWin /Scripting unloadScript "$plugin_name" >/dev/null 2>&1 || true
        qdbus org.kde.KWin /Scripting loadScript "$script_path" "$plugin_name" >/dev/null 2>&1 || return
        qdbus org.kde.KWin /Scripting start >/dev/null 2>&1 || true
      }

      dry_run=0
      if [ "''${1:-}" = "--dry-run" ]; then
        dry_run=1
        shift
      fi

      profile="''${1:-}"
      canonical_profile=""
      strategy=""
      target_width=""
      aspect=""
      game_width=""
      game_height=""
      game_refresh=""
      display_reason=""
      native_external_4k=0
      kwin_placement="none"

      case "$profile" in
        native|native-competitive)
          canonical_profile="native"
          strategy="native"
          target_width=0
          ;;
        native-1920|native-16x10-1920x1200|native-16x9-1920x1080)
          canonical_profile="native-1920"
          strategy="native"
          target_width=1920
          ;;
        native-2560)
          canonical_profile="native-2560"
          strategy="native"
          target_width=2560
          ;;
        native-3840)
          canonical_profile="native-3840"
          strategy="native"
          target_width=3840
          ;;
        gamescope-1920|gamescope-16x10-1920x1200|gamescope-16x9-1920x1080)
          canonical_profile="gamescope-1920"
          strategy="gamescope"
          target_width=1920
          ;;
        gamescope-2560)
          canonical_profile="gamescope-2560"
          strategy="gamescope"
          target_width=2560
          ;;
        gamescope-3840)
          canonical_profile="gamescope-3840"
          strategy="gamescope"
          target_width=3840
          ;;
        *)
          printf 'Unknown profile: %s\n' "$profile" >&2
          usage >&2
          exit 2
          ;;
      esac
      shift

      if [ "$canonical_profile" = "native" ]; then
        select_native_profile
      elif [ "$target_width" -eq 3840 ]; then
        select_fixed_16x9_profile "$target_width"
      else
        select_display_profile "$target_width"
      fi

      if [ "''${1:-}" != "--" ]; then
        usage >&2
        exit 2
      fi
      shift

      if [ "$#" -eq 0 ]; then
        printf 'No Steam command supplied. Use %%command%% after -- in Steam launch options.\n' >&2
        exit 2
      fi

      if [ "$strategy" = "native" ]; then
        launch_command=(gamemoderun mangohud "$@" -fullscreen "-ResX=$game_width" "-ResY=$game_height")
      else
        gamescope_args=(
          --backend wayland
          --output-width "$game_width"
          --output-height "$game_height"
          --nested-width "$game_width"
          --nested-height "$game_height"
          --nested-refresh "$game_refresh"
          --framerate-limit "$game_refresh"
          --scaler fit
          --mangoapp
          --force-windows-fullscreen
        )
        # Avoid Steam's nested-gamescope lag bomb by preventing Steam's
        # LD_PRELOAD hooks from loading into gamescope itself while preserving
        # them for the actual game process when Steam set them.
        launch_command=(env -u LD_PRELOAD gamescope "''${gamescope_args[@]}" -- env "LD_PRELOAD=''${LD_PRELOAD-}" "$@")
      fi

      if [ "$dry_run" -eq 0 ] && [ "$canonical_profile" = "native" ]; then
        configure_kwin_native_placement
      fi

      if [ "$dry_run" -eq 1 ]; then
        printf 'profile=%s\n' "$profile"
        printf 'canonical_profile=%s\n' "$canonical_profile"
        printf 'strategy=%s\n' "$strategy"
        printf 'aspect=%s\n' "$aspect"
        printf 'display_detection=%s\n' "$display_reason"
        printf 'kwin_placement=%s\n' "$kwin_placement"
        printf 'resolution=%sx%s\n' "$game_width" "$game_height"
        if [ "$strategy" = "gamescope" ]; then
          printf 'gamescope_fps_limit=%s\n' "$game_refresh"
          printf 'nested_refresh=%sHz\n' "$game_refresh"
        fi
        printf 'command:'
        printf ' %q' "''${launch_command[@]}"
        printf '\n'
        exit 0
      fi

      exec "''${launch_command[@]}"
    '';
  };
in
{
  config = {
    environment.systemPackages = (with pkgs; [
      steam-devices-udev-rules
      steam-run # Run non-Steam games/tools with Steam runtime
      moonlight-qt # Sunshine/Moonlight streaming client
    ]) ++ lib.optional cfg.profileLauncher.enable steamProfileLauncher;

    # Enable Gamemode (System-level optimization)
    programs.gamemode.enable = true;

    programs.steam = {
      enable = true;

      # Inject packages into the Steam FHS environment (64-bit targetPkgs)
      # These are visible inside the bubblewrap sandbox at /usr/bin and /usr/lib
      extraPackages = (with pkgs; [
        mangohud
        gamemode
        gamescope
      ]) ++ lib.optional cfg.profileLauncher.enable steamProfileLauncher;

      # Bubblewrap sandbox hardening
      # The NixOS steam wrapper auto-mounts every top-level directory (except
      # /nix, /dev, /proc, /etc, /tmp) read-write into the namespace.
      # extraBwrapArgs are appended after auto_mounts, so later --bind/--tmpfs
      # directives override earlier ones for the same path.
      package = pkgs.steam.override {
        # Inject MangoHud into multiPkgs so both 32-bit and 64-bit Vulkan
        # layer libraries are available inside the FHS namespace
        extraLibraries = pkgs: [ pkgs.mangohud ];
        extraBwrapArgs = [
          # Redirect home to an isolated sandbox directory
          "--bind"
          "/home/${userConfig.username}/steam-sandbox"
          "/home/${userConfig.username}"
          # Hide everything behind /mnt (LUKS volumes, external drives, etc.)
          "--tmpfs"
          "/mnt"
        ];
      };

      extraCompatPackages = [
        pkgs.proton-ge-bin # Declarative Proton-GE via STEAM_EXTRA_COMPAT_TOOLS_PATHS
      ];

      extest.enable = true; # Controller compatibility
    };

    # Ensure the sandbox home directory exists with correct ownership
    systemd.tmpfiles.rules = [
      "d /home/${userConfig.username}/steam-sandbox 0755 ${userConfig.username} users -"
    ];

    # Realtime scheduling permissions for games
    # Required because Steam runs in bubblewrap sandbox where capabilities don't work
    security.pam.loginLimits = [
      { domain = "@gamemode"; item = "nice"; type = "-"; value = "-20"; }
      { domain = userConfig.username; item = "rtprio"; type = "-"; value = "98"; }
      { domain = userConfig.username; item = "nice"; type = "-"; value = "-20"; }
      { domain = userConfig.username; item = "memlock"; type = "-"; value = "unlimited"; }
    ];
  };
}
