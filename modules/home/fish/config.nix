{ lib, config, pkgs, userConfig, isNixOS ? true, ... }:

let
  cfg = config.mine.home.fish;
  wrapHome = import ../../lib/mkPortableHomeConfig.nix { inherit isNixOS userConfig; };
  workingTreeInputs = lib.concatStringsSep " "
    (lib.mapAttrsToList (name: path: lib.escapeShellArg "${name}=${path}") cfg.workingTreeInputs);
in
wrapHome {
  warnings = lib.optional (cfg.updateInputsBeforeRebuild != [ ])
    "mine.home.fish.updateInputsBeforeRebuild is deprecated: nrs no longer updates lockfiles; update and commit pins separately.";
  home.packages = with pkgs; [
    bat
    fd
    fishPlugins.forgit
    fzf
    gnused
    jq
    lsd
    pandoc
    ripgrep
    tree
    yq
  ] ++ lib.optionals pkgs.stdenv.hostPlatform.isLinux [
    fishPlugins.fzf-fish
  ];

  programs.fish = {
    enable = true;

    shellAliases = {
      ".." = "cd ..";
      "..." = "cd ../..";
      bat = "bat --paging never";
      ls = "lsd";
      l = "lsd -l";
      ll = "lsd -la";
      lt = "lsd --tree";
      o = "opencode";
      v = "nvim";
    };

    shellAbbrs = {
      cat = "bat";
      # git staging / inspection
      ga = "git add";
      gb = "nvim -c 'Git branch'";
      gc = "nvim -c 'Git commit'";
      gd = "nvim -c 'Gdiffsplit'";
      gds = "nvim -c 'Gdiffsplit --staged'";
      gf = "nvim -c 'Git fetch'";
      gg = "nvim -c Git";
      gl = "nvim -c 'Git log --oneline --graph --decorate'";
      gp = "nvim -c 'Git push'";
      gs = "nvim -c Git";
      # rebase workflow
      gri = "nvim -c 'Git rebase -i'";
      grc = "nvim -c 'Git rebase --continue'";
      gra = "nvim -c 'Git rebase --abort'";
      grs = "nvim -c 'Git rebase --skip'";
      # merge workflow
      gm = "nvim -c 'Git merge'";
      gma = "nvim -c 'Git merge --abort'";
      # conflict resolution: open 3-way diff on conflicted file
      gx = "nvim -c 'Gdiffsplit!'";
      # stash
      gst = "nvim -c 'Git stash'";
      gstp = "nvim -c 'Git stash pop'";
      gstl = "nvim -c 'Git stash list'";
      # cherry-pick
      go = "nvim -c 'Git cherry-pick'";
    };

    functions = {
      nd = {
        description = "Enter a named devshell from the configured flake path (aws, media, etc).";
        body = ''
          set -l flake_path "${cfg.flakePath}"

          if not test -d "$flake_path"
            echo "Error: No flake found at $flake_path"
            return 1
          end

          set -l shell_name $argv[1]
          if test -z "$shell_name"
              nix develop $flake_path# --command fish
          else
              nix develop "$flake_path#$shell_name" --command fish
          end
        '';
      };

      mra = {
        description = "Stage all changes in repos registered by this myrepos workspace.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          set -l cmd mr --config .mrconfig -d . run git add -A
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
        '';
      };

      mrb = {
        description = "Show brief status for repos registered by this myrepos workspace.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          set -l cmd mr --config .mrconfig -d . brief
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
        '';
      };

      mrs = {
        description = "Show status for repos registered by this myrepos workspace.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          set -l cmd mr --config .mrconfig -d . status
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
        '';
      };

      mrc = {
        description = "Commit staged changes in repos registered by this myrepos workspace.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          # Guard so repos with nothing staged exit 0 instead of failing the run.
          set -l cmd mr --config .mrconfig -d . run sh -c 'git diff --cached --quiet || git commit "$@"' _ $argv
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
        '';
      };

      mrr = {
        description = "Reset repos to origin/main, discarding local commits and changes.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          # Fetch first, then force each repo onto origin/main and clean
          # untracked files so a later ff-only pull can never be blocked.
          set -l cmd mr --config .mrconfig -d . run sh -c 'git fetch origin && git reset --hard && git checkout -B main origin/main && git clean -fd'
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
        '';
      };

      mrpush = {
        description = "Push repos registered by this myrepos workspace.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          set -l cmd mr --config .mrconfig -d . run git push
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
        '';
      };

      mrpull = {
        description = "Pull repos and recover generated public/private flake lock conflicts.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          set -l cmd mr --config .mrconfig -d . run git pull --ff-only $argv
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
          set -l pull_status $status

          if test $pull_status -eq 0
            return 0
          end

          set -l recovered 0
          for repo in nixos-r6t nixos-r6t-private
            if not test -d "$repo/.git"
              continue
            end

            set -l repo_status (command git -C "$repo" status --short)
            if test (count $repo_status) -ne 1; or test "$repo_status[1]" != " M flake.lock"
              continue
            end

            set -l repo_branch (command git -C "$repo" branch --show-current)
            if test "$repo_branch" != main
              continue
            end

            set -l repo_upstream (command git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name "@{upstream}" 2>/dev/null)
            if test "$repo_upstream" != origin/main
              continue
            end

            set -l probe_cmd git -C "$repo" pull --ff-only $argv
            set -l probe_output (command $probe_cmd 2>&1)
            set -l probe_status $status
            if test $probe_status -eq 0
              continue
            end

            if not string match -q -- "*error: Your local changes to the following files would be overwritten by merge:*" $probe_output
              continue
            end
            if not string match -q -- "*flake.lock*" $probe_output
              continue
            end
            if not string match -q -- "*Aborting*" $probe_output
              continue
            end

            echo "Recovering $repo pull: restoring generated flake.lock mismatch."
            set -l restore_cmd git -C "$repo" restore -- flake.lock
            echo command (string join " " -- (string escape -- $restore_cmd))
            command $restore_cmd
            or return $pull_status
            set recovered 1
          end

          if test $recovered -eq 0
            return $pull_status
          end

          echo "Retrying workspace pull after flake.lock recovery."
          echo command (string join " " -- (string escape -- $cmd))
          command $cmd
        '';
      };

      fish_prompt = {
        body = ''
          ${if cfg.hostLabel != "" then "set -l short_host ${lib.escapeShellArg cfg.hostLabel}" else ''
          set -l host (hostname)
          set -l short_host (string sub -l 1 $host)""(string sub -s -1 $host)''}
          echo -n (set_color 3ddbd9)$USER(set_color normal)@(set_color 8d8d8d)$short_host
          echo -n (set_color 78a9ff)" "(prompt_pwd)
          if git rev-parse --is-inside-work-tree &>/dev/null
            set -l branch (git branch --show-current)
            if string match -q "*/*" $branch; or string match -q "*-*" $branch
              set -l short_branch (string replace -r '^([^/]+)/(.+)$' '$1/$2' $branch | \
                string replace -r '^([^/]+)/([^-]+)-(.+)$' '$1/$2-$3' | \
                string replace -r '([^/])[^/-]*' '$1' | \
                string replace -r '([^-])[^/-]*' '$1')
              echo -n (set_color be95ff)"  "$short_branch
            else
              echo -n (set_color be95ff)"  "$branch
            end
          end
          if test -n "$IN_NIX_SHELL"
            echo -n (set_color 82cfff)" ❄ "$DEVSHELL_NAME
          end
          if test -n "$VIRTUAL_ENV"
            echo -n (set_color 42be65)" "
          end
          echo -n (set_color normal)" > "
        '';
      };

      i = {
        description = "Switch AWS profile (or clear to default)";
        body = ''
          set -l profile_name $argv[1]
          if test -z "$profile_name"
            set -e AWS_PROFILE
            set -e AWS_ACCESS_KEY_ID
            set -e AWS_SECRET_ACCESS_KEY
            set -e AWS_SESSION_TOKEN
            set -e AWS_PROFILE_NAME
            echo "✓ Cleared AWS profile, using default"
          else if grep -q "^\[profile $profile_name\]" ~/.aws/config
            set -gx AWS_PROFILE $profile_name
            set -e AWS_ACCESS_KEY_ID
            set -e AWS_SECRET_ACCESS_KEY
            set -e AWS_SESSION_TOKEN
            set -e AWS_PROFILE_NAME
            echo "✓ Switched to AWS profile: $profile_name"
          else
            echo "❌ Profile '$profile_name' not found in ~/.aws/config"
            echo "Run 'ils' to list available profiles."
            return 1
          end
        '';
      };

      ils = {
        description = "List AWS profiles from ~/.aws/config";
        body = ''
          echo "Available AWS profiles (locally configured):"
          grep "^\[profile " ~/.aws/config | sed 's/\[profile \(.*\)\]/  - \1/'
        '';
      };

      iunset = {
        description = "Clear all AWS credentials and profile from environment";
        body = ''
          set -e AWS_PROFILE
          set -e AWS_ACCESS_KEY_ID
          set -e AWS_SECRET_ACCESS_KEY
          set -e AWS_SESSION_TOKEN
          set -e AWS_PROFILE_NAME
          echo "✓ Cleared AWS credentials"
        '';
      };

      fish_right_prompt = {
        body = ''
          # AWS credentials indicator
          set -l aws_indicator ""

          # Check for custom profile name first (set by 'i' function)
          if test -n "$AWS_PROFILE_NAME"
            set aws_indicator $AWS_PROFILE_NAME
          else if test -n "$AWS_DEFAULT_PROFILE"
            set aws_indicator $AWS_DEFAULT_PROFILE
          else if test -n "$AWS_PROFILE"
            set aws_indicator $AWS_PROFILE
          else if test -n "$AWS_SESSION_TOKEN"; or test -n "$AWS_ACCESS_KEY_ID"
            # No profile env var set but credentials present — use "default" profile
            set aws_indicator "default"
          end

          if test -n "$aws_indicator"
            # Use oxocarbon yellow (palette 3) for background, black for text
            echo -n (set_color 262626 --background ffe97b)"  $aws_indicator "(set_color normal)
          end
        '';
      };
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      # NixOS-specific rebuild function
      nrs = {
        description = "Rebuild committed code; --working-tree opts into local edits.";
        body = ''
          argparse --name=nrs 'w/working-tree' 'print' 'h/help' -- $argv
          or return 2
          if set -q _flag_help
            echo 'Usage: nrs [-w|--working-tree] [--print]'
            echo 'Default: committed flake HEAD and its locked dependencies.'
            echo '-w, --working-tree: tracked edits in the flake and configured local inputs.'
            echo '--print: show the rebuild command without running it.'
            return 0
          end
          if test (count $argv) -gt 0
            echo 'nrs: unexpected arguments; see nrs --help' >&2
            return 2
          end

          set -l flake_path ${lib.escapeShellArg cfg.flakePath}
          set -l repo_root (command git -C "$flake_path" rev-parse --show-toplevel)
          or return 1
          if test (path resolve -- "$flake_path") != "$repo_root"
            echo 'nrs: flakePath must be a Git repository root' >&2
            return 1
          end
          set -l flake_ref "git+file://"(string escape --style=url -- "$repo_root")
          set -l rebuild_flags --no-write-lock-file
          if set -q _flag_working_tree
            if not test -f "$flake_path/flake.nix"
              echo "nrs: missing $flake_path/flake.nix" >&2
              return 1
            end
            set -l working_inputs ${workingTreeInputs}
            for input in $working_inputs
              set -l pair (string split --max 1 '=' -- "$input")
              if not test -f "$pair[2]/flake.nix"
                echo "nrs: missing working-tree input $pair[1] at $pair[2]" >&2
                return 1
              end
              set -l input_root (command git -C "$pair[2]" rev-parse --show-toplevel)
              or return 1
              if test (path resolve -- "$pair[2]") != "$input_root"
                echo "nrs: working-tree input $pair[1] must be a Git repository root" >&2
                return 1
              end
              set -a rebuild_flags --override-input "$pair[1]" "git+file://"(string escape --style=url -- "$input_root")
            end
            echo 'nrs: WORKING TREE (tracked files only); lockfiles will not be written'
          else
            set -l revision (command git -C "$repo_root" rev-parse --verify HEAD)
            or return 1
            command git -C "$repo_root" cat-file -e "$revision:flake.nix"
            or return 1
            set -a rebuild_flags --no-update-lock-file
            set flake_ref "$flake_ref?rev=$revision"
            echo "nrs: COMMITTED $revision; dependencies come from that commit's lockfile"
          end
          set -l current_hostname (command hostname)
          or return 1
          set -l rebuild_cmd sudo nixos-rebuild switch --flake "$flake_ref#$current_hostname" $rebuild_flags
          echo (string join ' ' -- (string escape -- $rebuild_cmd))
          if set -q _flag_print
            return 0
          end
          command $rebuild_cmd
        '';
      };
    };

    interactiveShellInit = ''
      # Universal user paths
      fish_add_path $HOME/.nix-profile/bin
      fish_add_path $HOME/.local/bin

      # Ensure nix command is available (Determinate Nix installation)
      # This is especially important in devshells which strip system PATH
      fish_add_path /nix/var/nix/profiles/default/bin
    '';
  };

  programs.direnv = {
    enable = true;
    nix-direnv.enable = true;
  };
}
