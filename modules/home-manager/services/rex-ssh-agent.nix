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
      # rex forward labels its client with this machine's host name.
      self=$(uname -n)
      self=''${self%%.*}

      rex() { ${lib.escapeShellArg cfg.forward.rex} --autostart=false "$@"; }
      # Reaching a host can take over 3s, and one that is asleep takes the
      # whole timeout; each host is watched on its own so none holds up the
      # others.
      poll() { rex --timeout 10s "$@"; }
      declare -A owned=() forwarder=() carried=()

      # Whether pid is a forwarder this loop started that still runs. Only
      # running background jobs count: PIDs wrap within minutes here, so a
      # dead forwarder's PID soon belongs to some other process, and
      # kill -0 would accept it and kill would stop it.
      running() {
        local job
        [ -n "$1" ] || return 1
        for job in $(jobs -pr); do
          [ "$job" = "$1" ] && return 0
        done
        return 1
      }

      check() {
        me=$(poll "''${server[@]}" client ls --json | jq -c --arg label "$label" \
          '[.clients[] | select(.info.kind == "app" and .info.label == $label) | .client_id]') || return
        # Its warning about orphaned forwards would repeat every check.
        forwards=$(poll "''${server[@]}" forward ls --json 2>/dev/null) || return
        sessions=$(poll "''${server[@]}" ls --json | jq -r '.sessions[].session_id') || return

        for session in $sessions; do
          key="$host $session"
          blocks=$(poll "''${server[@]}" block ls -s "$session" --json) || continue
          now=$(jq --argjson me "$me" \
            'any(.blocks[]; .creator_name == "com.superlogical.terminal" and (.owner | IN($me[])))' <<<"$blocks")

          agentForwards=$(jq -c --argjson blocks "$blocks" --arg session "$session" '
            [$blocks.blocks[] | select(.label // "" | startswith("fwd -R ssh-agent:")) | .block_id] as $agents
            | [.forwards[] | select(.session_id == $session and (.block_id | IN($agents[])))]' <<<"$forwards")

          pid=''${forwarder[$key]:-}
          if running "$pid"; then
            # Another machine's forward replaces this one's, but this one's rex
            # forward ssh-agent can keep running without carrying anything
            # (seen after this Mac slept and another machine took the session
            # while its forward was away). Stop it, so the checks below can
            # take the session back as if it had died. Only once this one has
            # been seen up: a new forward can take longer than a check to
            # replace the one before it.
            # true when this machine's forward is the active one, false when
            # another machine's is, null when none is.
            active=$(jq --arg self "$self" \
              'map(select(.state == "active") | .client_label == $self) | first' <<<"$agentForwards")
            if [ "$active" = true ]; then
              carried[$key]=true
            elif [ "$active" = false ] && [ "''${carried[$key]:-false}" = true ]; then
              echo "stopping replaced forward to $session on $host"
              kill "$pid" 2>/dev/null || true
              pid=
            fi
          else
            pid=
          fi

          if [ "$now" = true ] && [ -z "$pid" ]; then
            up=$(jq 'any(.[]; .state == "active")' <<<"$agentForwards")
            others=$(jq --argjson me "$me" \
              'any(.blocks[]; .creator_name == "com.superlogical.terminal" and .owner != null and (.owner | IN($me[]) | not))' <<<"$blocks")
            if [ "''${owned[$key]:-false}" = false ] || [ "$up" = false ] || [ "$others" = false ]; then
              echo "forwarding $agent to $session on $host"
              # Run rex itself, not the function, so $! is rex's pid and the
              # kill above reaches it rather than a subshell around it.
              ${lib.escapeShellArg cfg.forward.rex} --autostart=false "''${server[@]}" \
                forward ssh-agent --session "$session" --agent "$agent" &
              forwarder[$key]=$!
              carried[$key]=false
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
          # Check when the server reports something that can change what to
          # forward: a block's owner changing (you typed in a terminal, or an
          # app left), a forward's block appearing or closing, a session
          # starting or ending. Client joins and leaves are left out, since
          # every rex call, including the checks', makes one. "connected"
          # marks each (re)connection, so a check also follows a sleep or a
          # lost connection; an unreachable server is retried every 10s.
          while true; do
            echo '{"type":"connected"}'
            rex --timeout 10s "''${server[@]}" events --all --json 2>/dev/null || true
            sleep 10
          done | jq --unbuffered -r '
            select(.type == "connected" or .type == "session_created" or .type == "session_destroyed"
              or (.type == "session_event"
                and (.payload.event.type | IN("block_owner_changed", "block_created", "block_closed"))))
            | .type' | {
            while true; do
              # stdin is the event stream, which neither the checks' rex calls
              # nor the forwarders they start may read. errexit would end this
              # host's loop the first time it is unreachable.
              check </dev/null || true
              # Wait for an event, and check anyway every 5 minutes in case one
              # was missed. After an event, let the burst settle, then check once.
              if read -r -t 300 _; then
                while read -r -t 1 _; do :; done
              elif [ $? -le 128 ]; then
                break
              fi
            done
          }
        ) &
      done
      # A loop should never end. If one does, exit so launchd or systemd
      # restarts everything, rather than run on without that host; they also
      # stop the other loops and their forwarders.
      wait -n || true
      echo "a host loop ended; exiting to be restarted" >&2
      exit 1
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
