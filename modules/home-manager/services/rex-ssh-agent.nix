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
  silo = import ./rex-silo.nix { inherit config lib pkgs; };

  # The forwarder reads claims from the Rex action below through one FIFO per
  # host it watches.
  claimDir = "${config.xdg.stateHome}/rex-ssh-agent";

  forwarder = pkgs.writeShellApplication {
    name = "rex-ssh-agent-forward";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.jq
    ];
    text = ''
      # A session has one forwarded agent and the newest wins. Replacing one
      # that is up moves signing, and approval prompts, to another machine, so
      # only a claim does that: this machine's Rex app taking a terminal (you
      # typed in it) or creating one (you opened it), or the claim command
      # (the Rex action "Forward This Mac's SSH Agent Here"). An app getting
      # its terminals back when it reconnects is not a claim, so a Mac waking
      # up in the background leaves the forward alone.
      # When no forward is up (after a restart, a sleep or a lost connection),
      # the machine whose app owns the session's focused terminal restores
      # it. If no app owns that terminal, this machine restores it only when
      # its app is the only one owning terminals there; otherwise it waits
      # for a claim, so two machines don't race.
      label=${lib.escapeShellArg cfg.label}
      agent=${lib.escapeShellArg cfg.forward.agent}
      hosts=(${lib.escapeShellArgs cfg.forward.to})
      claimDir=${lib.escapeShellArg claimDir}
      # rex forward labels its client with this machine's host name.
      self=$(uname -n)
      self=''${self%%.*}

      rex() { ${lib.escapeShellArg cfg.forward.rex} --autostart=false "$@"; }
      # Reaching a host can take over 3s, and one that is asleep takes the
      # whole timeout; each host is watched on its own so none holds up the
      # others.
      poll() { rex --timeout 10s "$@"; }
      # claims maps a session to the client that claimed one of its blocks
      # since its last successful check, or to "self" for the claim command.
      declare -A forwarder=() carried=() claims=() expires=()

      forget() {
        unset 'claims[$1]' 'expires[$1]'
      }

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
        clients=$(poll "''${server[@]}" client ls --json) || return
        me=$(jq -c --arg label "$label" \
          '[.clients[] | select(.info.kind == "app" and .info.label == $label) | .client_id]' <<<"$clients")
        apps=$(jq -c '[.clients[] | select(.info.kind == "app") | .client_id]' <<<"$clients")
        # Its warning about orphaned forwards would repeat every check.
        forwards=$(poll "''${server[@]}" forward ls -A --json 2>/dev/null) || return
        sessions=$(poll "''${server[@]}" ls --json | jq -r '.sessions[].session_id') || return

        # Manual claims are broadcast. Drop those for other hosts, but keep
        # this host's claims if reading an individual session fails.
        for session in "''${!claims[@]}"; do
          if ! grep -Fxq -- "$session" <<<"$sessions"; then forget "$session"; fi
        done

        for session in $sessions; do
          key="$host $session"
          blocks=$(poll "''${server[@]}" block ls -s "$session" --json) || continue

          agentForwards=$(jq -c --argjson blocks "$blocks" --arg session "$session" '
            [$blocks.blocks[] | select(.label // "" | startswith("fwd -R ssh-agent:")) | .block_id] as $agents
            | [.forwards[] | select(.session_id == $session and (.block_id | IN($agents[])))]' <<<"$forwards")
          # true when this machine's forward is the active one, false when
          # another machine's is, null when none is (missing or away).
          active=$(jq --arg self "$self" \
            'map(select(.state == "active") | .client_label == $self) | first' <<<"$agentForwards")

          claim=
          if (( EPOCHSECONDS < ''${expires[$session]:-0} )); then
            claim=''${claims[$session]}
          fi
          forget "$session"
          why=
          if [ "$claim" = self ]; then
            why="the claim command asked for it"
          elif [ -n "$claim" ] && jq -e --arg claim "$claim" 'any(.[]; . == $claim)' <<<"$me" >/dev/null; then
            why="this machine's app claimed a terminal"
          fi

          pid=''${forwarder[$key]:-}
          if running "$pid" && [ -n "$why" ] && [ "$active" != true ]; then
            # A claim, and this machine's forward isn't the active one (another
            # machine's is, or none is active / ours is away), so restart it to
            # take the session.
            kill "$pid" 2>/dev/null || true
            pid=
          elif running "$pid"; then
            # Another machine's forward replaces this one's, but this one's rex
            # forward ssh-agent can keep running without carrying anything
            # (seen after this Mac slept and another machine took the session
            # while its forward was away). Stop it, so the checks below treat
            # it as gone. Only once this one has been seen up: a new forward
            # can take longer than a check to replace the one before it.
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
          # This machine's forward carries the session, or is about to.
          [ -z "$pid" ] || continue

          if [ -z "$why" ]; then
            # Another machine's forward is up and nothing here claimed it.
            [ "$active" != false ] || continue
            # No forward is up, or the one up is this machine's but nothing
            # here runs it (left over from before this forwarder restarted).
            # session.view leaves out detached blocks, such as the forwards'
            # tunnels, so it is only read for the focused terminal's owner.
            view=$(poll "''${server[@]}" api call session.view \
              "$(jq -cn --arg session "$session" '{session_id: $session}')") || continue
            restore=$(jq -n --argjson view "$view" --argjson blocks "$blocks" \
              --argjson me "$me" --argjson apps "$apps" '
              ($view | .active_window_id as $window
                | [.windows[] | select(.window_id == $window) | .focused_block_id as $block
                  | .layers[].blocks[] | select(.block_id == $block) | .owner] | first) as $focused
              | if $focused != null and ($focused | IN($apps[])) then $focused | IN($me[])
                else [$blocks.blocks[] | select(.creator_name == "com.superlogical.terminal")
                    | .owner | select(. != null and IN($apps[]))] as $owners
                  | ($owners | length > 0) and all($owners[]; IN($me[]))
                end')
            [ "$restore" = true ] || continue
            why="no forward was up"
          fi

          echo "forwarding $agent to $session on $host: $why"
          # Run rex itself, not the function, so $! is rex's pid and the
          # kill above reaches it rather than a subshell around it.
          ${lib.escapeShellArg cfg.forward.rex} --autostart=false "''${server[@]}" \
            forward ssh-agent --session "$session" --agent "$agent" &
          forwarder[$key]=$!
          carried[$key]=false
        done
      }

      # Timestamp at the source so time spent queued or asleep counts too.
      # Keep an explicit "self" claim if another event arrives in the same burst.
      note() {
        if [ "$1" = claim ] && [ -n "$2" ] && [ -n "$3" ] && [[ $4 =~ ^[0-9]+$ ]] &&
          { [ "$3" = self ] || [ "''${claims[$2]:-}" != self ] || (( EPOCHSECONDS >= expires[$2] )); }; then
          claims[$2]=$3
          expires[$2]=$(( $4 + 30 ))
        fi
      }

      mkdir -p "$claimDir"
      for host in "''${hosts[@]}"; do
        (
          # This machine's own server is reached without -S.
          server=()
          if [ "$host" != "$label" ]; then server=(-S "$host"); fi
          fifo="$claimDir/$host"
          rm -f "$fifo"
          mkfifo "$fifo"
          {
            # Check when the server reports something that can change what
            # to forward: a block's owner changing (you typed in a terminal,
            # opened one, or an app left), a forward's block appearing or
            # closing, a session starting or ending. Client joins and leaves
            # are left out, since every rex call, including the checks',
            # makes one. "connected" marks each (re)connection, so a check
            # also follows a sleep or a lost connection; an unreachable
            # server is retried every 10s. An owner change that is a claim
            # (take or create) is passed on with its session and new owner.
            while true; do
              echo '{"type":"connected"}'
              rex --timeout 10s "''${server[@]}" events --all --json 2>/dev/null || true
              sleep 10
            done | jq --unbuffered -r '
              select(.type == "connected" or .type == "session_created" or .type == "session_destroyed"
                or (.type == "session_event" and (
                  .payload.event.type == "block_owner_changed"
                  or ((.payload.event.type | IN("block_created", "block_closed"))
                    and (.payload.event.payload.creator_name == null
                      or .payload.event.payload.creator_name == "com.superlogical.tunnel")
                    and (.payload.event.payload.label == null
                      or .payload.event.payload.label == ""
                      or (.payload.event.payload.label | startswith("fwd -R ssh-agent:")))))))
              | if .payload.event.type == "block_owner_changed"
                  and (.payload.event.payload.reason | IN("take", "create"))
                  and .payload.event.payload.owner != null
                then "claim \(.payload.session_id) \(.payload.event.payload.owner) \(now | floor)"
                else "check" end' &
            # The claim command writes "claim SESSION self TIMESTAMP" here.
            while true; do cat "$fifo" || sleep 10; done
          } | {
            while true; do
              # stdin is the event stream, which neither the checks' rex calls
              # nor the forwarders they start may read. errexit would end this
              # host's loop the first time it is unreachable.
              check </dev/null || true
              delay=300
              for session in "''${!claims[@]}"; do
                if (( EPOCHSECONDS >= expires[$session] )); then
                  forget "$session"
                else
                  delay=5
                fi
              done
              # Wait for an event, and check anyway every 5 minutes in case one
              # was missed. After an event, let the burst settle, then check once.
              if read -r -t "$delay" kind claimed by at; then
                note "$kind" "$claimed" "$by" "$at"
                while read -r -t 1 kind claimed by at; do note "$kind" "$claimed" "$by" "$at"; done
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

  # Moves a session's forwarded agent to this machine, for when you come back
  # to a terminal this machine's app already owns, which isn't a claim the
  # server reports. Takes the session's ID, or the current terminal's.
  claimer = pkgs.writeShellApplication {
    name = "rex-ssh-agent-claim";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = ''
      session=''${1:-}
      if [ -z "$session" ]; then
        session=$(${lib.escapeShellArg cfg.forward.rex} --autostart=false whoami --json | jq -er .session_id)
      fi
      # Session IDs are unique, so tell every host's loop; the one whose
      # server has the session takes it. A loop that isn't reading, such as
      # when the forwarder is stopped, would block the write forever.
      pids=()
      for host in ${lib.escapeShellArgs cfg.forward.to}; do
        fifo=${lib.escapeShellArg claimDir}/"$host"
        [ -p "$fifo" ] || continue
        # Don't create a regular file if the forwarder restarts between
        # the FIFO check and the write.
        timeout 3 dd of="$fifo" conv=nocreat,notrunc oflag=nofollow status=none \
          <<<"claim $session self $EPOCHSECONDS" &
        pids+=($!)
      done
      sent=false
      for pid in "''${pids[@]}"; do
        if wait "$pid"; then sent=true; fi
      done
      if [ "$sent" = false ]; then
        echo "rex-ssh-agent-claim: the forwarder isn't running" >&2
        exit 1
      fi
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
    ${lib.optionalString cfg.receive.silo silo.sign}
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
      claim = lib.mkOption {
        type = lib.types.str;
        readOnly = true;
        default = lib.getExe claimer;
        defaultText = lib.literalMD "the `rex-ssh-agent-claim` command";
        description = "Command that moves a Rex session's forwarded agent to this machine. Takes the session's ID, or the current terminal's when left out.";
      };
    };

    receive = {
      silo = lib.mkEnableOption "Silo signing and GitHub authentication from iOS-owned Rex panes";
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
    (lib.mkIf (cfg.receive.enable && cfg.receive.silo) silo.config)
    (lib.mkIf cfg.forward.enable {
      assertions = [
        {
          assertion = cfg.label != null;
          message = "services.rex-ssh-agent.forward needs services.rex-ssh-agent.label.";
        }
      ];

      home.packages = [ claimer ];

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
