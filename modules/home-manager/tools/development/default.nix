{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  inherit (pkgs.stdenv.hostPlatform) isDarwin;

  select-project = (import ./select-project.nix { inherit pkgs config; });

  # Hunk can't pair custom themes with the terminal's appearance, so `jb`
  # is defined per appearance. The theme-reload extension picks one to match
  # the terminal; tool-theme's config-active.toml is the default.
  hunkConfig = builtins.fromTOML (builtins.readFile ./hunk/config.toml);
  hunkConfigFor =
    mode:
    (pkgs.formats.toml { }).generate "hunk-config-${mode}.toml" (
      recursiveUpdate hunkConfig { themes.jb = hunkConfig.themes."jb-${mode}"; }
    );
  cfg = config.tools.development;

  # Turns commit signing off or back on for the current repo only, in git's
  # local config and jj's repo config, e.g. for local-only repos where
  # 1Password prompts are just noise. `on` removes the overrides so the
  # global settings apply again. jj signs only on push, so that is what gets
  # turned off there.
  repo-signing = pkgs.writeShellApplication {
    name = "repo-signing";
    runtimeInputs = [
      pkgs.git
      pkgs.jujutsu
    ];
    text = ''
      jj() { command jj --ignore-working-copy "$@"; }
      is_git=false
      is_jj=false
      git rev-parse --git-dir >/dev/null 2>&1 && is_git=true
      jj root >/dev/null 2>&1 && is_jj=true
      if ! $is_git && ! $is_jj; then
        echo "repo-signing: not in a git or jj repo" >&2
        exit 1
      fi

      case "''${1:-status}" in
        off)
          if $is_git; then
            git config --local commit.gpgSign false
            git config --local tag.gpgSign false
          fi
          if $is_jj; then
            jj config set --repo revsets.git-sign-on-push "none()"
          fi
          ;;
        on)
          if $is_git; then
            git config --local --unset commit.gpgSign || true
            git config --local --unset tag.gpgSign || true
          fi
          if $is_jj; then
            jj config unset --repo revsets.git-sign-on-push 2>/dev/null || true
            # Set by older versions of this script.
            jj config unset --repo signing.behavior 2>/dev/null || true
          fi
          ;;
        status) ;;
        *)
          echo "usage: repo-signing [off|on|status]" >&2
          exit 2
          ;;
      esac

      if $is_git; then
        echo "git: commit.gpgSign=$(git config --get commit.gpgSign || echo false)"
      fi
      if $is_jj; then
        echo "jj:  revsets.git-sign-on-push=$(jj config get revsets.git-sign-on-push 2>/dev/null || echo unset)"
      fi
    '';
  };
in
{
  options.tools.development = {
    enable = mkEnableOption "Development environment with tools and services for development.";
  };

  config = mkIf cfg.enable {
    #------------------------------------------------------------------------
    # General
    #------------------------------------------------------------------------
    home.shellAliases = {
      # Git
      ga = "git add";
      gaa = "git add --all";
      gc = "git commit";
      gp = "git push";
      gpl = "git pull";
      gt = "git tag";
      gcp = "git cherry-pick";
      gignore = "git update-index --assume-unchanged";
      gunignore = "git update-index --no-assume-unchanged";
      gignored = "git ls-files -v | grep '^[[:lower:]]'";
      # JJ
      js = "jj st";
      jn = "jj new";
      je = "jj edit";
      jd = "jj desc";
      # jf -> jr to get the latest changes from the remote and rebase
      # the current bookmark on top of the latest trunk.
      jf = "jj git fetch";
      jr = "jj retrunk";
      # ja -> jp to push the current bookmark to the remote.
      jt = "jj bookmark advance";
      ja = "jj bookmark advance";
      jp = "jj git push";
    };

    #------------------------------------------------------------------------
    # Env vars
    #------------------------------------------------------------------------
    xdg.configFile = {
      "hunk/config-light.toml".source = hunkConfigFor "light";
      "hunk/config-dark.toml".source = hunkConfigFor "dark";
      "hunk/config.toml".source = config.lib.file.mkOutOfStoreSymlink "${config.xdg.configHome}/hunk/config-active.toml";
      "hunk/extensions/theme-reload.ts".source = ./hunk/extensions/theme-reload.ts;
      "ideavim/ideavimrc".text = ''
        source ${./vim/vimrc}
        ${builtins.readFile ./vim/ideavimrc}
      '';
      "jj/config.toml".text = import ./jj/config.nix {
        inherit isDarwin lib pkgs;
        # Verify signatures against the same signers as git
        allowedSigners = config.programs.git.settings.gpg.ssh.allowedSignersFile or null;
      };
      "opencode/opencode.json".source = ./opencode/opencode.json;
      "opencode/plugins/local-cache.ts".source = ./opencode/plugins/local-cache.ts;
      "opencode/plugins/worktree.ts".source = pkgs.replaceVars ./opencode/plugins/worktree.ts {
        claudeWorktree = lib.getExe pkgs.claude-worktree;
      };
    };
    home.activation.hunkTheme = mkIf (!config.services.tool-theme.enable) (
      lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        run ln -sf "${config.xdg.configHome}/hunk/config-light.toml" "${config.xdg.configHome}/hunk/config-active.toml"
      ''
    );

    #---------------------------------------------------------------------
    # Packages
    #---------------------------------------------------------------------
    home.packages = [
      pkgs.gh
      pkgs.jujutsu # Alternative VCS
      pkgs.nodejs # TODO: check if need this
      pkgs.watchman # Needed for Jujutsu register-snapshot-trigger

      pkgs.aws_cd_deployments
      pkgs.aws_ec2_instances
      repo-signing
    ]
    ++ optional isDarwin pkgs.uv;

    #---------------------------------------------------------------------
    # Programs
    #---------------------------------------------------------------------

    # Starship's jj modules run `jj show` without --ignore-working-copy, so give
    # starship a jj that always passes it. The watchman snapshot trigger keeps
    # the working copy commit up to date. Binary wrappers avoid starting bash on
    # every prompt. The shim is linked outside /nix/store because starship's
    # nix_shell heuristic treats any /nix/store entry in PATH as a nix shell.
    xdg.dataFile."starship/bin/jj".source = pkgs.runCommand "jj-ignore-working-copy" {
      nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
    } "makeWrapper ${pkgs.jujutsu}/bin/jj $out --add-flags --ignore-working-copy";
    programs.starship.package = pkgs.symlinkJoin {
      name = "starship";
      meta.mainProgram = "starship"; # for lib.getExe in the starship module
      paths = [ pkgs.starship ];
      nativeBuildInputs = [ pkgs.makeBinaryWrapper ];
      postBuild = "wrapProgram $out/bin/starship --prefix PATH : ${config.xdg.dataHome}/starship/bin";
    };

    # Enables direnv to automatically switch environments in project directories.
    programs.direnv = {
      enable = true;
      nix-direnv.enable = true;
      enableBashIntegration = true;
      enableZshIntegration = true;
      silent = true;
    };
    programs.direnv-instant = {
      enable = true;
    };
    programs.zsh = {
      enable = true;
      initContent =
        # bash
        ''
          # Select and cd to the project directory
          function select-project() { ${select-project}/bin/select-project "$@" }
          function prd() {
            local p first rest
            p=$(select-project "$@")
            read -r first rest <<< "$p"

            if [[ "$first" == "p" ]]; then
              p="$rest"
              if [ -n "$p" ]; then
                cd "$p"
              else
                echo "No project provided."
              fi
            else
              if [ -n "$p" ]; then
                cd "$p"
                  #  eval "$(${pkgs.direnv}/bin/direnv export zsh)"
                nvim
              else
                echo "No project provided."
              fi
            fi
          }
        '';
    };
  };
}
