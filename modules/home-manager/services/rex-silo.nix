# Mobile side of rex-ssh-agent. Silo's identity and pairing state belong to
# the login user and are created interactively, never during a Nix build.
{
  config,
  lib,
  pkgs,
}:
let
  cfg = config.services.rex-ssh-agent;
  darwin = pkgs.stdenv.hostPlatform.isDarwin;
  home = config.home.homeDirectory;
  silo = lib.getExe pkgs.silo-agent;
  configDir =
    if darwin then "${home}/Library/Application Support/silo" else "${config.xdg.configHome}/silo";
  socket = "${home}/.silo/agent.sock";
  keys = "${home}/.ssh/silo";

  selectAgent = pkgs.writeShellApplication {
    name = "rex-ssh-agent-select";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      # Ask at the start of an operation. The session's focused block can
      # belong to a different client, and focus can change during approval.
      mode=''${REX_SSH_MODE:-auto}
      case "$mode" in
        mobile|desktop) ;;
        auto)
          mode=desktop
          if [[ -n ''${REX_BLOCK:-} && -z ''${NO1P:-} && -z ''${SSH_CONNECTION:-} ]]; then
            cli=${lib.escapeShellArg cfg.forward.rex}
            if [[ ! -x $cli ]]; then cli=rex; fi
            rex_local() { "$cli" --autostart=false --timeout 2s "$@"; }
            if owner=$(rex_local block call -b "$REX_BLOCK" size | jq -er '.owner // empty') &&
              rex_local client ls --json | jq -e --arg id "$owner" '
                any(.clients[]; .client_id == $id and .info.kind == "app"
                  and .info.platform == "ios" and .connection_state == "connected")
              ' >/dev/null; then
              mode=mobile
            fi
          fi
          ;;
        *) echo "REX_SSH_MODE must be auto, desktop or mobile" >&2; exit 2 ;;
      esac
      case ''${1:-} in
        --mobile) [[ $mode == mobile ]] ;;
        "") echo "$mode" ;;
        *) echo "usage: rex-ssh-agent-select [--mobile]" >&2; exit 2 ;;
      esac
    '';
  };

  # Home Manager loads this service before the first pairing. A clean exit
  # keeps it dormant until setup creates the identity and starts it.
  start = pkgs.writeShellScript "start-silo-agent" ''
    test -f ${lib.escapeShellArg configDir}/config.json || exit 0
    exec ${silo} start
  '';

  setup = pkgs.writeShellApplication {
    name = "rex-silo-setup";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      case ''${1:-} in
        ""|--keys-only) ;;
        *) echo "usage: rex-silo-setup [--keys-only]" >&2; exit 2 ;;
      esac
      if [[ ! -f ${lib.escapeShellArg configDir}/config.json ]]; then
        ${silo} init ${lib.optionalString (cfg.label != null) "--name ${lib.escapeShellArg cfg.label}"}
      fi
      ${
        if darwin then
          ''
            /bin/launchctl kickstart "gui/$UID/org.nix-community.home.silo-agent"
          ''
        else
          ''
            /run/current-system/sw/bin/systemctl --user start silo-agent.service
          ''
      }
      for _ in {1..50}; do
        [[ -S ${lib.escapeShellArg socket} ]] && break
        sleep 0.2
      done
      if [[ ! -S ${lib.escapeShellArg socket} ]]; then
        echo "Silo socket unavailable. Check silo-agent status." >&2
        exit 1
      fi
      if [[ ''${1:-} != --keys-only ]]; then
        echo "Create two phone keys named github and signing. Compare both pairing codes before accepting."
        ${silo} pair
      fi
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT
      ${silo} keys --write-pub "$tmp"
      for key in github signing; do
        if [[ ! -s "$tmp/$key.pub" || -e "$tmp/$key-2.pub" ]]; then
          echo "Expected exactly one Silo key named $key. Fix the names and run rex-silo-setup --keys-only." >&2
          exit 1
        fi
      done
      install -d -m700 ${lib.escapeShellArg keys}
      for key in github signing; do
        install -m644 "$tmp/$key.pub" ${lib.escapeShellArg keys}/"$key.pub"
        echo "$key public key:"
        cat "$tmp/$key.pub"
      done
    '';
  };
in
{
  # Git and jj both pass a file containing the configured SSH public key
  # to -Y sign. Replace only our usual key, never another repo's signer.
  sign = ''
    if [[ $1 == -Y && $2 == sign ]] && ${lib.getExe selectAgent} --mobile; then
      args=("$@")
      for ((i=2; i+1<$#; i++)); do
        if [[ ''${args[i]} == -f ]]; then
          if ${pkgs.gnugrep}/bin/grep -Fxq -- ${lib.escapeShellArg cfg.receive.key} "''${args[i+1]}"; then
            export SSH_AUTH_SOCK=${lib.escapeShellArg socket}
            key=${lib.escapeShellArg keys}/signing.pub
            if [[ ! -S $SSH_AUTH_SOCK || ! -s $key ]]; then
              echo "Mobile signing unavailable. Run rex-silo-setup and check silo-agent status." >&2
              exit 1
            fi
            args[i+1]=$key
            exec ${pkgs.openssh}/bin/ssh-keygen "''${args[@]}"
          fi
          break
        fi
      done
    fi
  '';

  config = {
    home.packages = [
      pkgs.silo-agent
      selectAgent
      setup
    ];

    launchd.agents.silo-agent = lib.mkIf darwin {
      enable = true;
      config = {
        ProgramArguments = [ (toString start) ];
        RunAtLoad = true;
        KeepAlive.SuccessfulExit = false;
        StandardErrorPath = "${home}/Library/Logs/silo-agent.log";
      };
    };
    systemd.user.services.silo-agent = lib.mkIf (!darwin) {
      Unit.Description = "Silo iPhone SSH agent";
      Service = {
        ExecStart = toString start;
        Restart = "on-failure";
        RestartSec = 10;
      };
      Install.WantedBy = [ "default.target" ];
    };

    # Match the original name so private deployment aliases pointing at
    # github.com keep their own identities.
    programs.ssh.settings.rex-silo = lib.hm.dag.entryBefore [ "no1p" "rex-forwarded-agent" "all" ] {
      header = ''Match originalhost github.com,ssh.github.com exec "${lib.getExe selectAgent} --mobile"'';
      IdentityAgent = socket;
      IdentityFile = [ "${keys}/github.pub" ];
      IdentitiesOnly = true;
    };
  };
}
