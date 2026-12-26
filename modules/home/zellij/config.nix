{ lib, config, userConfig, isNixOS ? true, ... }:

let
  # From options, not function args: profiles direct-import this file
  # (DENDRITIC.md), where function defaults are not honored.
  cfg = config.mine.home.zellij;
  wrapHome = import ../../lib/mkPortableHomeConfig.nix { inherit isNixOS userConfig; };
  p = (import ../../lib/palette.nix).zellijRgb;

  # Per-host name (options.nix hostSlug) keeps `zellij ls` distinct across machines.
  sessionName = "fish-main" + (if cfg.hostSlug == "" then "" else "-${cfg.hostSlug}");

  # Expand ~ here: escapeShellArg quoting suppresses fish's own tilde expansion.
  addKeyPaths = map
    (k:
      if lib.hasPrefix "~/" k
      then "${userConfig.homeDirectory}/${lib.removePrefix "~/" k}"
      else k)
    cfg.sshzAddKeys;

  oxocarbonTheme = ''
    themes {
        oxocarbon {
            // ribbon = mode indicators and tabs in the status/compact bar
            ribbon_selected {
                // active tab / active mode: teal bg, dark text
                base ${p.base00}
                background ${p.teal}
                emphasis_0 ${p.pink}
                emphasis_1 ${p.lightpink}
                emphasis_2 ${p.green}
                emphasis_3 ${p.blue}
            }
            ribbon_unselected {
                // inactive tabs / other modes: base01 sits above violet-tinted bar
                // emphasis_1 = alternate tab bg — base02 instead of hot pink
                base ${p.base04}
                background ${p.base01}
                emphasis_0 ${p.pink}
                emphasis_1 ${p.base02}
                emphasis_2 ${p.green}
                emphasis_3 ${p.blue}
            }
            // bare text (Ctrl/Alt modifier labels etc.); dark violet bar bg
            text_unselected {
                base ${p.lightblue}
                background ${p.darkviolet}
                // emphasis_0 = non-Normal/non-Locked modes (TAB, PANE, RESIZE, etc.)
                // violet — distinct from Normal (green) and active tab (teal)
                emphasis_0 ${p.violet}
                // emphasis_1 = unused in compact-bar currently, keep as blue
                emphasis_1 ${p.blue}
                // emphasis_2 = NORMAL mode indicator
                emphasis_2 ${p.green}
                // emphasis_3 = LOCKED mode indicator
                emphasis_3 ${p.pink}
            }
            text_selected {
                base ${p.base05}
                background ${p.base02}
                emphasis_0 ${p.teal}
                emphasis_1 ${p.blue}
                emphasis_2 ${p.green}
                emphasis_3 ${p.pink}
            }
            // table components (session manager etc.)
            table_title {
                base ${p.teal}
                background ${p.base01}
                emphasis_0 ${p.blue}
                emphasis_1 ${p.green}
                emphasis_2 ${p.lightpink}
                emphasis_3 ${p.violet}
            }
            table_cell_unselected {
                base ${p.base04}
                background ${p.base01}
                emphasis_0 ${p.teal}
                emphasis_1 ${p.blue}
                emphasis_2 ${p.green}
                emphasis_3 ${p.pink}
            }
            table_cell_selected {
                base ${p.base05}
                background ${p.base02}
                emphasis_0 ${p.teal}
                emphasis_1 ${p.blue}
                emphasis_2 ${p.green}
                emphasis_3 ${p.pink}
            }
            // list components (search results etc.)
            list_unselected {
                base ${p.base04}
                background ${p.base00}
                emphasis_0 ${p.teal}
                emphasis_1 ${p.blue}
                emphasis_2 ${p.green}
                emphasis_3 ${p.pink}
            }
            list_selected {
                base ${p.base05}
                background ${p.base02}
                emphasis_0 ${p.teal}
                emphasis_1 ${p.blue}
                emphasis_2 ${p.green}
                emphasis_3 ${p.pink}
            }
            // pane frames
            frame_unselected {
                base ${p.base02}
                background ${p.base00}
                emphasis_0 ${p.base03}
                emphasis_1 0
                emphasis_2 0
                emphasis_3 0
            }
            frame_selected {
                base ${p.teal}
                background ${p.base00}
                emphasis_0 ${p.blue}
                emphasis_1 0
                emphasis_2 0
                emphasis_3 0
            }
            frame_highlight {
                base ${p.lightpink}
                background ${p.base00}
                emphasis_0 ${p.pink}
                emphasis_1 0
                emphasis_2 0
                emphasis_3 0
            }
            // exit code indicators (zellij run panes)
            exit_code_success {
                base ${p.green}
                background 0
                emphasis_0 ${p.teal}
                emphasis_1 0
                emphasis_2 0
                emphasis_3 0
            }
            exit_code_error {
                base ${p.pink}
                background 0
                emphasis_0 ${p.lightpink}
                emphasis_1 0
                emphasis_2 0
                emphasis_3 0
            }
            multiplayer_user_colors {
                player_1 ${p.lightpink}
                player_2 ${p.blue}
                player_3 0
                player_4 ${p.green}
                player_5 ${p.cyan}
                player_6 0
                player_7 ${p.pink}
                player_8 0
                player_9 0
                player_10 0
            }
        }
    }
  '';
in
wrapHome {
  xdg.configFile."zellij/layouts/custom-compact-top.kdl" = {
    source = ./custom-compact-top.kdl;
  };
  programs.zellij = {
    # does nothing and throws a warning when enableFishIntegration = false
    attachExistingSession = false;
    enable = true;
    # possible compat issues with latest fish
    enableFishIntegration = false;
    extraConfig = oxocarbonTheme;
    settings = {
      env = {
        TERM = "xterm-256color";
      };
      show_startup_tips = false;
      on_force_close = "detach";
      simplified_ui = true;
      session_name = sessionName;
      attach_to_session = true;
      hide_tabs_bar_when_one_tab = true;
      # Resolved on PATH, not as a store path: a zellij server outlives its
      # generation, and a held store path stops resolving after switch + GC.
      default_shell = "fish";
      default_layout = "custom-compact-top";
      pane_frames = true;
      scrollback_editor = "nvim";
      theme = "oxocarbon";
      keybinds = {
        unbind = [
          "Ctrl g"
          "Ctrl p"
          "Ctrl n"
          "Ctrl t"
          "Ctrl s"
          "Ctrl o"
          "Ctrl m"
          # zellij 0.45 defaults that collide with what runs INSIDE the panes.
          "Ctrl q" # Quit: one keystroke kills the session and every job in it
          "Ctrl h" # Move mode: swallows nvim's ZellijNavigateLeft <C-h>
          "Ctrl b" # Tmux mode: swallows Claude Code's Ctrl+B (background a task)
          "Alt p" # TogglePaneInGroup: swallows Claude Code's Alt+P (switch model)
          "Alt Shift p" # ToggleGroupMarking, the other half of pane groups
          "Alt o" # MoveTab right: swallows Claude Code's Alt+O (fast mode)
          "Alt i" # MoveTab left, the pair of Alt o; Tab mode still moves tabs
        ];
        normal = {
          "bind \"Super g\"" = { SwitchToMode._args = [ "Locked" ]; };
          "bind \"Super p\"" = { SwitchToMode._args = [ "Pane" ]; };
          "bind \"Super r\"" = { SwitchToMode._args = [ "Resize" ]; };
          "bind \"Super t\"" = { SwitchToMode._args = [ "Tab" ]; };
          "bind \"Super s\"" = { SwitchToMode._args = [ "Scroll" ]; };
          "bind \"Super o\"" = { SwitchToMode._args = [ "Session" ]; };
          "bind \"Super m\"" = { SwitchToMode._args = [ "Move" ]; };
          "bind \"Alt n\"" = { NewPane = { }; };
          # Alt h/j/k/l intentionally left at zellij defaults
          "bind \"Alt 1\"" = { GoToTab = 1; };
          "bind \"Alt 2\"" = { GoToTab = 2; };
          "bind \"Alt 3\"" = { GoToTab = 3; };
          "bind \"Alt 4\"" = { GoToTab = 4; };
          "bind \"Alt 5\"" = { GoToTab = 5; };
          "bind \"Alt 6\"" = { GoToTab = 6; };
          "bind \"Alt 7\"" = { GoToTab = 7; };
          "bind \"Alt 8\"" = { GoToTab = 8; };
          "bind \"Alt 9\"" = { GoToTab = 9; };
          "bind \"Alt t\"" = { NewTab = { }; };
          "bind \"Alt r\"" = { SwitchToMode._args = [ "RenameTab" ]; };
          # Alt [ / Alt ] left at defaults (PreviousSwapLayout / NextSwapLayout)
        };
        locked = {
          "bind \"Super g\"" = { SwitchToMode._args = [ "Normal" ]; };
        };
      };
    };
  };

  # Lives here, not in the fish leaf: needs this module's options. HM's fish
  # module gates on programs.fish.enable, so inert on hosts without fish.
  xdg.configFile."fish/completions/sshz.fish" = lib.mkIf (cfg.sshzHosts != { }) {
    text = ''
      complete -c sshz -f -n '__fish_is_first_arg' -a '${lib.concatStringsSep " " (lib.attrNames cfg.sshzHosts)}'
    '';
  };

  programs.fish.functions.sshz = {
    description = "ssh to a host and attach its persistent zellij session";
    wraps = "ssh";
    body = ''
      if test (count $argv) -eq 0
          echo "usage: sshz <host> [ssh args...]" >&2
          return 2
      end
      ${lib.optionalString (cfg.sshzHosts != { }) ''

      switch $argv[1]
      ${lib.concatStrings (lib.mapAttrsToList (n: h: ''
          case ${lib.escapeShellArg n}
              set argv[1] ${lib.escapeShellArg h}
      '') cfg.sshzHosts)}
      end
      ''}

      # An empty agent forwards nothing: remote git cannot push or sign.
      # Re-add also when a key's *-cert.pub sibling is missing from the agent:
      # short-lived certs (Midway reissues daily) expire while the plain key
      # stays, silently breaking cert-based auth (code.aws.dev GitLab).
      # Not AddKeysToAgent in ~/.ssh/config: work hosts rewrite that file.
      ${if addKeyPaths == [ ] then "true" else ''
        set -l __sshz_keys ${lib.escapeShellArgs addKeyPaths}
        set -l __sshz_need 0
        if not ssh-add -l >/dev/null 2>&1
            set __sshz_need 1
        else
            for __sshz_k in $__sshz_keys
                if test -r "$__sshz_k-cert.pub"; and not ssh-add -L 2>/dev/null | string match -qr -- '-cert-v01@openssh\.com'
                    set __sshz_need 1
                end
            end
        end

        if test $__sshz_need -eq 1
            ssh-add $__sshz_keys >/dev/null 2>&1
            if not ssh-add -l >/dev/null 2>&1
                echo "sshz: local ssh-agent holds no keys; git on $argv[1] cannot push or sign." >&2
            end
        end
      ''}

      # Stable agent socket: a zellij server keeps the env of its first
      # connection, whose socket dies on disconnect; relinking on reattach
      # gives existing panes a live agent again.
      # Bare `zellij`: the REMOTE host's session_name/attach_to_session pick
      # the session, so this works against hosts whose slug it cannot know.
      set -l script 'if [ -n "$SSH_AUTH_SOCK" ]; then ln -sfn "$SSH_AUTH_SOCK" "$HOME/.ssh/agent.sock"; fi; SSH_AUTH_SOCK="$HOME/.ssh/agent.sock"; export SSH_AUTH_SOCK; exec zellij'

      # bash -lc: a LOGIN shell sources /etc/profile, putting nix on PATH so
      # bare `zellij` resolves; sshd's default non-login shell would not. bash
      # because every host has it and fish cannot parse this POSIX script.
      # Single-quoted so the outer shell passes it through unexpanded.
      set -l remote "bash -lc '$script'"

      # -A: remote git auth/signing uses the local agent; no key lives there.
      ssh -t -A $argv "$remote"
      set -l rc $status

      # Restore input modes LOCALLY so a dead remote connection cannot skip
      # it: when the connection dies before zellij's cleanup (wssh proxy EPIPE
      # on teardown), the kitty keyboard/mouse/bracketed-paste flags stay on
      # and the local terminal mis-encodes keypresses until restarted. Pop the
      # keyboard stack, then clear outright; fish re-enables paste on prompt.
      if isatty stdout
          printf '\e[<u\e[=0;1u'                          # kitty keyboard: pop, then clear
          printf '\e[?1000l\e[?1002l\e[?1003l\e[?1006l'   # mouse reporting off
          printf '\e[?2004l'                              # bracketed paste off
      end

      switch $rc
          case 255 # ssh's own failure code, not zellij's
              echo "sshz: ssh failed to reach $argv[1]." >&2
          case 127 # remote: command not found
              echo "sshz: no zellij on $argv[1] (is nix installed and on its login PATH?)" >&2
      end

      return $rc
    '';
  };
}
