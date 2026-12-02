{
  config,
  lib,
  pkgs,
  ...
}:
# Lends this machine's SSH agent to the Rex sessions it uses on other
# machines, and lets ssh and commit signing in Rex terminals here use an agent
# another machine lends, so keys are approved on the machine you sit at.
# https://www.superlogical.com/rex/docs/reference/cli#rex-forward-ssh-agent
let
  cfg = config.services.rex-ssh-agent;
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;

  forwarder = pkgs.writeShellApplication {
    name = "rex-ssh-agent-forward";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      # A session is in use from this machine when this machine's Rex app owns
      # one of its terminals, which the app takes when you type in it. A session
      # has one forwarded agent and the newest wins, so forward when this machine
      # takes a terminal there, and again while it owns one but no forward is up
      # (after a restart, a lost connection or a crash). Also take it back when
      # another machine's forward is up but no other app owns a terminal there:
      # that forward is left over from typing there briefly, and keeping it
      # would sign with, and ask for approval on, a machine nobody is at. While
      # both own terminals the newest still wins, so they don't take turns.
      label=${lib.escapeShellArg cfg.label}
      agent=${lib.escapeShellArg cfg.forward.agent}
      hosts=(${lib.escapeShellArgs cfg.forward.to})

      rex() { ${lib.escapeShellArg cfg.forward.rex} --autostart=false "$@"; }
      # Reaching a host can take over 3s, and one that is asleep takes the
      # whole timeout; each host is watched on its own so neither holds up the
      # others.
      poll() { rex --timeout 10s "$@"; }
      declare -A owned=() forwarder=()

      check() {
        me=$(poll "''${server[@]}" client ls --json | jq -c --arg label "$label" \
          '[.clients[] | select(.info.kind == "app" and .info.label == $label) | .client_id]') || return
        forwards=$(poll "''${server[@]}" forward ls --json) || return
        sessions=$(poll "''${server[@]}" ls --json | jq -r '.sessions[].session_id') || return

        for session in $sessions; do
          key="$host $session"
          blocks=$(poll "''${server[@]}" block ls -s "$session" --json) || continue
          now=$(jq --argjson me "$me" \
            'any(.blocks[]; .creator_name == "com.superlogical.terminal" and (.owner | IN($me[])))' <<<"$blocks")

          pid=''${forwarder[$key]:-}
          if [ "$now" = true ] && ! { [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; }; then
            up=$(jq -n --argjson blocks "$blocks" --argjson forwards "$forwards" --arg session "$session" '
              [$blocks.blocks[] | select(.label // "" | startswith("fwd -R ssh-agent:")) | .block_id] as $agents
              | any($forwards.forwards[]; .session_id == $session and .state == "active" and (.block_id | IN($agents[])))')
            others=$(jq --argjson me "$me" \
              'any(.blocks[]; .creator_name == "com.superlogical.terminal" and .owner != null and (.owner | IN($me[]) | not))' <<<"$blocks")
            if [ "''${owned[$key]:-false}" = false ] || [ "$up" = false ] || [ "$others" = false ]; then
              echo "forwarding $agent to $session on $host"
              rex "''${server[@]}" forward ssh-agent --session "$session" --agent "$agent" &
              forwarder[$key]=$!
            fi
          fi
          owned[$key]=$now
        done
      }

      for host in "''${hosts[@]}"; do
        (
          # This machine's own server is reached without -S.
          server=()
          if [ "$host" != "$label" ]; then server=(-S "$host"); fi
          while true; do
            # errexit would end this host's loop the first time it is unreachable.
            check || true
            sleep 3
          done
        ) &
      done
      wait
    '';
  };

  # Succeeds when SSH_AUTH_SOCK offers receive.key: the agent a Rex forwarder
  # lends, or one forwarded with ssh -A. Otherwise SSH_AUTH_SOCK is this
  # machine's own agent, such as macOS's empty launchd agent or GNOME Keyring's.
  forwardedAgent = pkgs.writeShellScript "rex-forwarded-agent" ''
    ${pkgs.coreutils}/bin/timeout 5 ${pkgs.openssh}/bin/ssh-add -L 2>/dev/null |
      ${pkgs.gnugrep}/bin/grep -qF ${lib.escapeShellArg cfg.receive.key}
  '';

  # Signs with the forwarded agent when there is one, else with this
  # machine's signer.
  signer = pkgs.writeShellScript "rex-ssh-sign" ''
    if ${forwardedAgent}; then
      exec ${pkgs.openssh}/bin/ssh-keygen "$@"
    fi
    exec ${lib.escapeShellArg cfg.receive.signProgram} "$@"
  '';
in
{
  options.services.rex-ssh-agent = {
    label = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "mini0";
      description = "This machine's Rex label: its Rex app's client label and its host label on the other machines.";
    };

    forward = {
      enable = lib.mkEnableOption "forwarding this machine's SSH agent to the Rex sessions its Rex app uses on the hosts in `to`";
      to = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [
          "mini0"
          "mba0"
        ];
        description = "Host labels to forward to. This machine's own label means its own server, so that coming back to it takes its sessions back.";
      };
      agent = lib.mkOption {
        type = lib.types.str;
        default =
          if isDarwin then
            "${config.home.homeDirectory}/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
          else
            "${config.home.homeDirectory}/.1password/agent.sock";
        description = "Socket of the agent to forward (default: 1Password's).";
      };
      rex = lib.mkOption {
        type = lib.types.str;
        default =
          if isDarwin then
            "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
          else
            "${config.home.profileDirectory}/bin/rex";
        description = "The rex command.";
      };
    };

    receive = {
      enable = lib.mkEnableOption "ssh, git and jj signing using an agent another machine forwards, through Rex or ssh -A";
      key = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUOOm/kpbXdO0Zg7XzDK3W67QUCZ/jutXK8w+pgoZqq";
        description = "A public key (type and base64) that only the forwarded agents offer, which tells them from an agent of this machine.";
      };
      signProgram = lib.mkOption {
        type = lib.types.str;
        default =
          if isDarwin then
            "/Applications/1Password.app/Contents/MacOS/op-ssh-sign"
          else
            lib.getExe' pkgs._1password-gui "op-ssh-sign";
        description = "Signer to use when no forwarded agent answers.";
      };
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.forward.enable {
      assertions = [
        {
          assertion = cfg.label != null;
          message = "services.rex-ssh-agent.forward needs services.rex-ssh-agent.label.";
        }
      ];

      launchd.agents.rex-ssh-agent-forward = lib.mkIf isDarwin {
        enable = true;
        config = {
          ProgramArguments = [ (lib.getExe forwarder) ];
          KeepAlive = true;
          RunAtLoad = true;
          StandardOutPath = "${config.home.homeDirectory}/Library/Logs/rex-ssh-agent-forward.log";
          StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/rex-ssh-agent-forward.log";
        };
      };

      systemd.user.services.rex-ssh-agent-forward = lib.mkIf (!isDarwin) {
        Unit.Description = "Forward this machine's SSH agent to the Rex sessions it uses";
        Service = {
          ExecStart = lib.getExe forwarder;
          Restart = "always";
          RestartSec = 10;
        };
        Install.WantedBy = [ "default.target" ];
      };
    })

    (lib.mkIf cfg.receive.enable {
      assertions = [
        {
          assertion = cfg.receive.key != null;
          message = "services.rex-ssh-agent.receive needs services.rex-ssh-agent.receive.key.";
        }
      ];
      # Must come before any block that sets IdentityAgent, since ssh keeps the
      # first value it finds.
      programs.ssh.settings.rex-forwarded-agent = {
        header = "Match host * exec \"${forwardedAgent}\"";
        IdentityAgent = "SSH_AUTH_SOCK";
      };
      programs.git.settings.gpg.ssh.program = "${signer}";
      # conf.d overrides jj/config.toml.
      xdg.configFile."jj/conf.d/rex-ssh-agent.toml".text = ''
        [signing.backends.ssh]
        program = "${signer}"
      '';
    })
  ];
}
