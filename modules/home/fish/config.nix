{ lib, config, pkgs, userConfig, isNixOS ? true, ... }:

let
  cfg = config.mine.home.fish;
  wrapHome = import ../../lib/mkPortableHomeConfig.nix { inherit isNixOS userConfig; };
  rebuildUpdateInputs = lib.concatStringsSep " " (map lib.escapeShellArg cfg.updateInputsBeforeRebuild);
in
wrapHome {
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
          set -l cmd mr --config .mrconfig -d . run git commit $argv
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
        description = "Pull repos registered by this myrepos workspace.";
        body = ''
          if not test -f .mrconfig
            echo "Error: run from a myrepos workspace root containing .mrconfig"
            return 2
          end
          set -l cmd mr --config .mrconfig -d . run git pull --ff-only $argv
          echo command (string join " " -- (string escape -- $cmd))
          set -l log_file (mktemp -t mrpull.XXXXXX)
          or return 1

          command $cmd 2>&1 | tee $log_file
          set -l statuses $pipestatus
          set -l pull_status $statuses[1]

          if test $pull_status -eq 0
            command rm -f "$log_file"
            return 0
          end

          set -l pull_output (string collect < $log_file)
          command rm -f "$log_file"

          set -l private_repo nixos-r6t-private
          if not string match -q -- "*mr run: */$private_repo*error: Your local changes to the following files would be overwritten by merge:*flake.lock*Aborting*" $pull_output
            return $pull_status
          end

          if not test -d "$private_repo/.git"
            return $pull_status
          end

          set -l private_status (command git -C "$private_repo" status --short)
          if test (count $private_status) -ne 1; or test "$private_status[1]" != " M flake.lock"
            return $pull_status
          end

          set -l private_branch (command git -C "$private_repo" branch --show-current)
          if test "$private_branch" != main
            return $pull_status
          end

          set -l private_upstream (command git -C "$private_repo" rev-parse --abbrev-ref --symbolic-full-name "@{upstream}" 2>/dev/null)
          if test "$private_upstream" != origin/main
            return $pull_status
          end

          echo "Recovering nixos-r6t-private pull: restoring generated flake.lock mismatch and retrying."
          set -l restore_cmd git -C "$private_repo" restore -- flake.lock
          echo command (string join " " -- (string escape -- $restore_cmd))
          command $restore_cmd
          or return $pull_status

          set -l retry_cmd git -C "$private_repo" pull --ff-only $argv
          echo command (string join " " -- (string escape -- $retry_cmd))
          command $retry_cmd
          set -l retry_status $status
          if test $retry_status -ne 0
            return $retry_status
          end

          echo command (string join " " -- (string escape -- $restore_cmd))
          command $restore_cmd
          or return 1

          if type -q nix
            set -l metadata_cmd nix flake metadata --refresh --no-write-lock-file "$private_repo"
            echo command (string join " " -- (string escape -- $metadata_cmd))
            command $metadata_cmd >/dev/null
            set -l metadata_status $status
            if test $metadata_status -ne 0
              return $metadata_status
            end
          end
        '';
      };

      fish_prompt = {
        body = ''
          set -l host (hostname)
          set -l short_host (string sub -l 1 $host)""(string sub -s -1 $host)
          echo -n (set_color 3ddbd9)$USER(set_color normal)@(set_color 8d8d8d)$short_host
          echo -n (set_color 78a9ff)" "(prompt_pwd)
          if git rev-parse --is-inside-work-tree &>/dev/null
            set -l branch (git branch --show-current)
            if string match -q "*/*" $branch; or string match -q "*-*" $branch
              set -l short_branch (string replace -r '^([^/]+)/(.+)$' '$1/$2' $branch | \
                string replace -r '^([^/]+)/([^-]+)-(.+)$' '$1/$2-$3' | \
                string replace -r '([^/])[^/-]*' '$1' | \
                string replace -r '([^-])[^/-]*' '$1')
              echo -n (set_color be95ff)" 🌱 "$short_branch
            else
              echo -n (set_color be95ff)" 🌱 "$branch
            end
          end
          if test -n "$IN_NIX_SHELL"
            echo -n (set_color 82cfff)" ❄ "$DEVSHELL_NAME
          end
          if test -n "$VIRTUAL_ENV"
            echo -n (set_color 42be65)" 🐍"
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
            echo -n (set_color 262626 --background ffe97b)" ☁ $aws_indicator "(set_color normal)
          end
        '';
      };
    } // lib.optionalAttrs pkgs.stdenv.hostPlatform.isLinux {
      # NixOS-specific rebuild function
      nrs = {
        description = "Run nixos-rebuild switch --flake for the current host.";
        body = ''
          set flake_path "${cfg.flakePath}"
          set -l update_inputs ${rebuildUpdateInputs}
          set current_hostname (hostname)
          set -l update_cmd nix flake update --flake "$flake_path" $update_inputs
          set -l rebuild_cmd sudo nixos-rebuild switch --flake "$flake_path#$current_hostname"
          set -l rebuild_display (string join " " -- (string escape -- $rebuild_cmd))
          if test (count $update_inputs) -gt 0
            set -l update_display (string join " " -- (string escape -- $update_cmd))
            echo "$update_display && $rebuild_display"
          else
            echo $rebuild_display
          end
          echo "nixos-rebuild for: $current_hostname"
          echo "flake: $flake_path#$current_hostname"
          if test (count $update_inputs) -gt 0
            echo "updating flake inputs: $update_inputs"
            $update_cmd
          end
          $rebuild_cmd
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
