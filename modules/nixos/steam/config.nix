{ lib, config, pkgs, userConfig, ... }:

let
  cfg = config.mine.steam;
  steamProfileLauncher = pkgs.writeShellApplication {
    name = "steam-profile-launcher";
    runtimeInputs = with pkgs; [
      coreutils
      gamemode
      gamescope
      mangohud
    ];
    text = ''
      set -euo pipefail

      usage() {
        cat <<'EOF'
      Usage: steam-profile-launcher [--dry-run] <profile> -- <steam command...>

      Profiles:
        native-competitive  GameMode + MangoHud, display-native low-latency profile
        native-1920     GameMode + MangoHud, appends -ResX/-ResY
        native-2560     GameMode + MangoHud, appends -ResX/-ResY
        native-3840     GameMode + MangoHud, fixed 16:9, appends -ResX/-ResY
        gamescope-1920  Windowed Gamescope, fps limited by Gamescope, LD_PRELOAD workaround, no GameMode
        gamescope-2560  Windowed Gamescope, fps limited by Gamescope, LD_PRELOAD workaround, no GameMode
        gamescope-3840  Windowed Gamescope, fixed 16:9, fps limited by Gamescope, LD_PRELOAD workaround, no GameMode

      Resolution/FPS selection:
        native-competitive uses the external 16:9 display's preferred mode, or 2560x1600 internal fallback.
        Connected external 16:9 DRM display present: WIDTHx9/16 @ 240 FPS
        Otherwise assume the usable screen is 16:10: WIDTHx10/16 @ 180 FPS
        3840 profiles are always 16:9 and skip external display detection.
        Active window/output placement is ignored.

      Legacy aliases:
        native-16x10-1920x1200, native-16x9-1920x1080 -> native-1920
        gamescope-16x10-1920x1200, gamescope-16x9-1920x1080 -> gamescope-1920

      Prefer native profiles first. Gamescope profiles are for A/B testing or
      games that need resolution spoofing/upscaling.

      Steam launch option example:
        steam-profile-launcher native-1920 -- %command%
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

      select_native_competitive_profile() {
        local status_file connector_dir connector_name status mode_file mode width height

        aspect="16:10"
        game_width=2560
        game_height=1600
        game_refresh=180
        display_reason="no connected external 16:9 DRM display preferred mode found; using internal native fallback"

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
            width="''${mode%x*}"
            height="''${mode#*x}"
            aspect="16:9"
            game_width="$width"
            game_height="$height"
            game_refresh=240
            display_reason="connected external 16:9 DRM display $connector_name has preferred mode $mode"
            return
          fi
        done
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

      case "$profile" in
        native-competitive)
          canonical_profile="native-competitive"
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

      if [ "$canonical_profile" = "native-competitive" ]; then
        select_native_competitive_profile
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
        launch_command=(gamemoderun mangohud "$@" "-ResX=$game_width" "-ResY=$game_height")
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

      if [ "$dry_run" -eq 1 ]; then
        printf 'profile=%s\n' "$profile"
        printf 'canonical_profile=%s\n' "$canonical_profile"
        printf 'strategy=%s\n' "$strategy"
        printf 'aspect=%s\n' "$aspect"
        printf 'display_detection=%s\n' "$display_reason"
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
