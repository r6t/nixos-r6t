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

      ${lib.optionalString (cfg.profileLauncher.driPrime != null) ''
        export DRI_PRIME=${lib.escapeShellArg cfg.profileLauncher.driPrime}
      ''}

      usage() {
        cat <<'EOF'
      Usage: steam-profile-launcher [--dry-run] <profile> -- <steam command...>

      Profiles:
        native              GameMode + MangoHud, no game/display flags
        native-competitive  GameMode only; host modes, no overlay or nested compositor
        gamescope-1080      Fullscreen Gamescope at 1920x1080@240
        gamescope-1440      Fullscreen Gamescope at 2560x1440@240
        gamescope-4k        Fullscreen Gamescope at 3840x2160@240

      Diagnostic/legacy aliases:
        native-1920, native-2560, native-3840 -> native
        gamescope-1920 -> gamescope-1080
        gamescope-2560 -> gamescope-1440
        gamescope-3840 -> gamescope-4k

      Steam launch option example:
        steam-profile-launcher native -- %command%
      EOF
      }

      dry_run=0
      if [ "''${1:-}" = "--dry-run" ]; then
        dry_run=1
        shift
      fi

      profile="''${1:-}"
      canonical_profile=""
      strategy=""
      game_width=""
      game_height=""
      game_refresh=""

      case "$profile" in
        native|native-1920|native-2560|native-3840|native-16x10-1920x1200|native-16x9-1920x1080)
          canonical_profile="native"
          strategy="native"
          ;;
        native-competitive)
          canonical_profile="native-competitive"
          strategy="native-competitive"
          ;;
        gamescope-1080|gamescope-1920|gamescope-16x10-1920x1200|gamescope-16x9-1920x1080)
          canonical_profile="gamescope-1080"
          strategy="gamescope"
          game_width=1920
          game_height=1080
          game_refresh=240
          ;;
        gamescope-1440|gamescope-2560)
          canonical_profile="gamescope-1440"
          strategy="gamescope"
          game_width=2560
          game_height=1440
          game_refresh=240
          ;;
        gamescope-4k|gamescope-3840)
          canonical_profile="gamescope-4k"
          strategy="gamescope"
          game_width=3840
          game_height=2160
          game_refresh=240
          ;;
        *)
          printf 'Unknown profile: %s\n' "$profile" >&2
          usage >&2
          exit 2
          ;;
      esac
      shift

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
        launch_command=(gamemoderun mangohud "$@")
      elif [ "$strategy" = "native-competitive" ]; then
        launch_command=(gamemoderun "$@")
      else
        gamescope_args=(
          -f
          -W "$game_width"
          -H "$game_height"
          -w "$game_width"
          -h "$game_height"
          -r "$game_refresh"
          --framerate-limit "$game_refresh"
          -S fit
          --mangoapp
        )
        launch_command=(env -u LD_PRELOAD gamescope "''${gamescope_args[@]}" -- env "LD_PRELOAD=''${LD_PRELOAD-}" gamemoderun "$@" -windowed "-ResX=$game_width" "-ResY=$game_height")
      fi

      if [ "$dry_run" -eq 1 ]; then
        printf 'profile=%s\n' "$profile"
        printf 'canonical_profile=%s\n' "$canonical_profile"
        printf 'strategy=%s\n' "$strategy"
        printf 'DRI_PRIME=%s\n' "''${DRI_PRIME-<unset>}"
        if [ "$strategy" = "gamescope" ]; then
          printf 'resolution=%sx%s\n' "$game_width" "$game_height"
          printf 'gamescope_fps_limit=%s\n' "$game_refresh"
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
    mine.steam.sandboxDir = lib.mkDefault "/home/${userConfig.username}/steam-sandbox";

    environment.systemPackages = (with pkgs; [
      steam-devices-udev-rules
      steam-run # Run non-Steam games/tools with Steam runtime
      moonlight-qt # Sunshine/Moonlight streaming client
    ]) ++ lib.optional cfg.profileLauncher.enable steamProfileLauncher;

    # Enable Gamemode (System-level optimization)
    programs.gamemode.enable = true;
    users.users.${userConfig.username}.extraGroups = [ "gamemode" ];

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
          cfg.sandboxDir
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
      "d ${cfg.sandboxDir} 0755 ${userConfig.username} users -"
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
