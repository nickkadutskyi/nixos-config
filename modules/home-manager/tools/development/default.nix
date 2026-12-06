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
  cfg = config.tools.development;

  # Turns commit signing off or back on for the current repo only, in git's
  # local config and jj's repo config, e.g. for local-only repos where
  # 1Password prompts are just noise. `on` removes the overrides so the
  # global settings apply again. jj runs with --ignore-working-copy so that
  # a snapshot doesn't sign (and prompt) while signing is being turned off.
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
            jj config set --repo signing.behavior drop
          fi
          ;;
        on)
          if $is_git; then
            git config --local --unset commit.gpgSign || true
            git config --local --unset tag.gpgSign || true
          fi
          if $is_jj; then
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
        echo "jj:  signing.behavior=$(jj config get signing.behavior 2>/dev/null || echo unset)"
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
    };
    home.file = {
      ".aws/config".text = # confini
        ''
          [default]
          region = us-west-2
          [profile epicure-nimbi-staging]
          region = us-west-2
          [profile epicure-nimbi-prod]
          region = us-west-2
          [profile kadu-main]
          region = us-west-2
          '';
    };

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
      pkgs.attic-push-devenv
      repo-signing
    ];

    #---------------------------------------------------------------------
    # Programs
    #---------------------------------------------------------------------

    # PyPI install so the [ssh] extra can pin paramiko<4. The executable lands in ~/.local/bin.
    programs.uv = {
      enable = isDarwin;
      tool.packages = [
        "sqlit-tui[ssh,postgres,cockroachdb,mysql,duckdb,bigquery,d1]"
      ];
    };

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
          function handle-tmux(){
            local p name code acc sess TMUX_BIN
            TMUX_BIN=${pkgs.tmux}/bin/tmux
            p="$1"
            if [ -n "$p" ]; then
              name="''${p%/}" && name="''${name##*/}" && name="''${name//[:,. ]/_}"
              code="''${p%/*}" && code=''${code##*/} && code=''${code#"''${code%%[!0]*}"} && code="''${code//[:,. ]/_}"
              acc="''${p%/*}" && acc=''${acc%/*} && acc=''${acc##*/} && acc="''${acc//[:,. ]/_}"
              sess="$name"
              if ! $TMUX_BIN has-session -t="$sess" 2>/dev/null; then
                $TMUX_BIN new -ds "$sess" -c "$p" -n "$sess" \; select-pane -t "$sess":1.1 -T "$sess"
                $TMUX_BIN send-keys -t "$sess" "ready-tmux" ^M
              fi
              if [[ -z "$TMUX" ]]; then
                $TMUX_BIN attach -t "$sess"
              else
                $TMUX_BIN switchc -t "$sess"
              fi
            else
              echo "No project provided."
            fi
          }
          function prot() {
            local p name code acc sess TMUX_BIN
            p=$(select-project -t "$@")
            handle-tmux "$p"
          }
          function prd() {
            local p name code acc sess TMUX_BIN
            p=$(select-project -t "$@")
            read -r first rest <<< "$p"

            if [[ "$first" == "p" ]]; then
              p="$rest"
              if [ -n "$p" ]; then
                cd "$p"
              else
                echo "No project provided."
              fi
            elif [[ "$first" == "t" ]]; then
              p="$rest"
              if [ -n "$p" ]; then
                handle-tmux "$p"
              else
                echo "No project provided."
              fi
            elif [[ "$first" == "d" ]]; then
              p="$rest"
              if [ -n "$p" ]; then
                cd "$p"
                if command -v sqlit >/dev/null 2>&1; then
                  if [[ "$(uname -s)" == "Darwin" ]]; then
                    export SSH_AUTH_SOCK="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
                  else
                    export SSH_AUTH_SOCK="$HOME/.1password/agent.sock"
                  fi
                  sqlit .
                else
                  echo "sqlit is not available."
                fi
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
