{ pkgs, ... }:
# Switches this machine (nix-darwin or NixOS) to nixos-config-private, run as
# `switch` (`switch --dry-run` only reports what it would do; `switch --yes`
# activates even an unchanged system without asking). It asks for sudo
# itself, only to activate. Fetching runs as you with your environment, so ssh
# picks the right agent: 1Password locally, the forwarded one over SSH.
# `sudo switch` still works, but sudo drops SSH_CONNECTION and SSH_AUTH_SOCK,
# so ssh then asks this machine's 1Password, which over SSH means a prompt on
# a screen nobody is looking at.
#
# 1. Updates both checkouts from origin: fetches, then moves a checkout to the
#    new main only when it has no local work (a jj working copy that is an
#    empty, undescribed commit on main, or a clean git branch). Otherwise, or
#    when offline, it warns and builds the checkout as it is.
# 2. Builds nixos-config-private, overriding its locked nixos-config with the
#    local nixos-config checkout when that has uncommitted changes, is ahead of
#    the lock, or has diverged from it. A checkout behind the lock is not used:
#    that would undo changes already in the lock. Both build as path: flakes,
#    like the Makefile, so files git doesn't track count: jj leaves new files
#    untracked in git, and git+file: would leave them out of the build.
#    (A path: override has no commit, so the system shows no
#    configurationRevision.) rom shows the build's progress.
# 3. Shows what changes against the running system (`dix diff`), then sets the
#    system profile and activates it, like darwin-rebuild or nixos-rebuild.
#    When the build is the system already running, it asks first (unless
#    --yes), and without a terminal it skips activating.
#
# The pane is titled "Switching <host>", and every step is reported to the
# terminal with the Program Status Protocol, the build with a percentage:
# https://www.superlogical.com/rex/docs/build/program-status
#
# Both checkouts are looked up in ~/Developer, then in ~/.config, where the
# NixOS machines keep them.
# git and jj always run as the calling user, so they never write root-owned
# files into the checkouts.
let
  git = "${pkgs.git}/bin/git";
  jj = "${pkgs.jujutsu}/bin/jj";
  jq = "${pkgs.jq}/bin/jq";
  timeout = "${pkgs.coreutils}/bin/timeout";
  readlink = "${pkgs.coreutils}/bin/readlink";
  onePasswordAgent =
    if pkgs.stdenv.hostPlatform.isDarwin then
      "Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
    else
      ".1password/agent.sock";

  # Turns Nix's internal-JSON log into status reports with a percentage, such
  # as "<host>: building 3/12, foo-1.2". Prints one whenever its text changes.
  # The numbers are Nix's: activity types 103 (all copies), 104 (all builds),
  # 105 (one build) and 108 (one substitution), and result type 105 (progress
  # as [done, expected, running, failed]). Nix finds work as it goes, so the
  # total can still grow and the percentage can drop.
  buildProgress =
    pkgs.writeText "switch-build-progress.jq"
      # jq
      ''
        def name: sub("^/nix/store/[a-z0-9]+-"; "") | sub("\\.drv$"; "");
        def total($type): [.counts[] | select(.type == $type)]
          | {done: (map(.done) | add // 0), expected: (map(.expected) | add // 0)};
        def phase($verb; $count; $activity):
          "\($verb) \($count.done)/\($count.expected)"
          + ([.running[] | select(.type == $activity)] | last | if . then ", \(.name)" else "" end);
        def report:
          total(104) as $builds | total(103) as $copies
          | ($builds.expected + $copies.expected) as $expected
          | if $expected == 0 then null else
              ([99, (($builds.done + $copies.done) * 100 / $expected | floor)] | min) as $percent
              | (if any(.running[]; .type == 105) or ($builds.expected > 0 and $copies.done >= $copies.expected)
                 then phase("building"; $builds; 105)
                 else phase("downloading"; $copies; 108) end) as $message
              | "\u001b]7501;state=working:app=switch:msg=\("\($host): \($message)" | @base64):progress=\($percent)\u001b\\"
            end;

        foreach (inputs | select(startswith("@nix ")) | .[5:] | fromjson?) as $e (
          {all: {}, counts: {}, running: [], report: null, changed: false};
          .report as $last
          | if $e.action == "start" and ($e.type == 103 or $e.type == 104) then
              .all["\($e.id)"] = $e.type
            elif $e.action == "start" and ($e.type == 105 or $e.type == 108) then
              .running += [{id: $e.id, type: $e.type, name: ($e.fields[0] | name)}]
            elif $e.action == "stop" then
              .running |= map(select(.id != $e.id))
            elif $e.action == "result" and $e.type == 105 and .all["\($e.id)"] then
              .counts["\($e.id)"] = {type: .all["\($e.id)"], done: $e.fields[0], expected: $e.fields[1]}
            else . end
          | .report = report
          | .changed = (.report != $last);
          if .changed then .report // empty else empty end
        )
      '';
in
pkgs.writeShellScriptBin "switch"
  # bash
  ''
    set -euo pipefail

    HOST=${
      if pkgs.stdenv.hostPlatform.isDarwin then "$(/usr/sbin/scutil --get LocalHostName)" else "$(</proc/sys/kernel/hostname)"
    }

    # Titles and status reports go to stderr as it is here (fd 3), so they still
    # reach the terminal from inside a pipeline.
    exec 3>&2

    # Names the pane after the machine that switches, which over ssh isn't the
    # one in front of you. The shell sets its own title again at the next prompt.
    set_title() {
      if [ -t 3 ]; then
        printf '\033]0;%s\007' "$1" >&3 || :
      fi
    }

    # Rex Program Status Protocol (OSC 7501). The terminal routes each
    # report to the right pane, including over ssh -t.
    status_sequence() {
      local msg
      msg=$(printf '%s' "$2" | ${pkgs.coreutils}/bin/base64 -w0) || return 0
      printf '\033]7501;state=%s:app=switch:msg=%s%s\033\\' "$1" "$msg" "''${3:+:kind=$3}"
    }

    # report <state> <message> [kind]
    report() {
      if [ -t 3 ]; then
        status_sequence "$@" >&3 || :
      fi
    }

    # step <what it's doing> [hint]: reports the step, and names it if it fails.
    STEP=starting
    step() {
      STEP=$1
      report working "$HOST: $1''${2:+ ($2)}"
    }

    # Ends the build's progress reports, so that a late one can't replace the
    # report that follows.
    PROGRESS_PID=""
    stop_progress() {
      exec 4>&-
      if [ -n "$PROGRESS_PID" ]; then
        wait "$PROGRESS_PID" 2>/dev/null || :
        PROGRESS_PID=""
      fi
    }

    LINK_DIR=""
    RESULT="$HOST: switch finished"
    finish() {
      local code=$?
      if [ -n "$PROGRESS_PID" ]; then
        kill "$PROGRESS_PID" 2>/dev/null || :
        stop_progress
      fi
      if [ -n "$LINK_DIR" ]; then
        rm -rf "$LINK_DIR" || :
      fi
      case "$code" in
        0) report done "$RESULT" ;;
        129|130|143) report idle "$HOST: switch cancelled while $STEP" ;;
        *) report error "$HOST: failed while $STEP (exit $code)" ;;
      esac
    }
    trap finish EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    set_title "Switching $HOST"
    step starting

    DRY_RUN=0
    YES=0
    for arg in "$@"; do
      case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        -y | --yes) YES=1 ;;
        *)
          echo "usage: switch [--dry-run] [-y|--yes]" >&2
          exit 2
          ;;
      esac
    done

    RED='\033[0;31m'
    YELLOW='\033[1;33m'
    GREEN='\033[0;32m'
    NC='\033[0m'
    say() { echo -e "''${GREEN}switch:''${NC} $*"; }
    warn() { echo -e "''${YELLOW}switch: $*''${NC}" >&2; }
    loud() { echo -e "''${RED}switch: $*''${NC}" >&2; }

    IS_ROOT=0
    [ "$(id -u)" -eq 0 ] && IS_ROOT=1

    # The caller's home. sudo on NixOS sets HOME to root's, so look it up from
    # SUDO_USER instead of trusting HOME.
    if [ "$IS_ROOT" -eq 1 ] && [ -n "''${SUDO_USER:-}" ]; then
      USERHOME=''${USERHOME:-$(eval echo "~$SUDO_USER")}
    else
      USERHOME=''${USERHOME:-$HOME}
    fi

    # Under sudo, the SSH agent for fetching: the caller's if sudo kept it,
    # otherwise this machine's 1Password. Not needed without sudo, where the
    # caller's own environment and ~/.ssh/config decide.
    SSH_SOCK=""
    if [ "$IS_ROOT" -eq 1 ]; then
      SSH_SOCK=''${SSH_AUTH_SOCK:-}
      if [ -z "$SSH_SOCK" ] || [ ! -S "$SSH_SOCK" ]; then
        SSH_SOCK="$USERHOME/${onePasswordAgent}"
        [ -S "$SSH_SOCK" ] || SSH_SOCK=""
      fi
      if [ -n "''${SUDO_USER:-}" ]; then
        warn "run \`switch\` without sudo: it asks for sudo itself, and fetching then uses your SSH agent (including a forwarded one over SSH)"
      fi
    fi

    # Runs a command as the calling user: directly without sudo, keeping their
    # environment; under sudo, as SUDO_USER with their home (and so their git
    # and jj config and SSH setup).
    as_user() {
      if [ "$IS_ROOT" -eq 1 ] && [ -n "''${SUDO_USER:-}" ]; then
        sudo -u "$SUDO_USER" env HOME="$USERHOME" ''${SSH_SOCK:+SSH_AUTH_SOCK="$SSH_SOCK"} "$@"
      else
        "$@"
      fi
    }

    # sudo keeps the caller's HOME, which Nix refuses to use as root ("$HOME is
    # not owned by you"). The checkouts are found through USERHOME, so only Nix
    # sees root's home.
    if [ "$IS_ROOT" -eq 1 ]; then
      export HOME=~root
    fi

    PROJECT_ROOTS=(Developer .config)

    # Prints the first $USERHOME/<root>/<name> that exists.
    find_checkout() {
      local root
      for root in "''${PROJECT_ROOTS[@]}"; do
        if [ -d "$USERHOME/$root/$1" ]; then
          echo "$USERHOME/$root/$1"
          return
        fi
      done
    }

    # Fetches a checkout and moves it to the fetched main when it has no local
    # work. Never fails the switch: on any problem it warns and leaves the
    # checkout as it is.
    update_checkout() {
      local dir=$1 name
      name=$(basename "$dir")

      [ -d "$dir/.jj" ] || [ -d "$dir/.git" ] || return 0
      step "fetching $name" "check for SSH approval"
      say "$name: fetching (approve in 1Password if it asks)..."

      if [ -d "$dir/.jj" ]; then
        local jjr=(${jj} -R "$dir" --quiet) origin parent state
        if ! as_user ${timeout} 30 "''${jjr[@]}" git fetch 2>/dev/null; then
          warn "$name: fetch failed or timed out (offline? 1Password not approved?), using it as it is"
          return 0
        fi
        # Compare the working copy's parent with origin's main directly, not
        # with the local main bookmark, which an earlier fetch may have left
        # behind.
        origin=$(as_user "''${jjr[@]}" log -r 'main@origin' --no-graph -T commit_id 2>/dev/null) || origin=""
        parent=$(as_user "''${jjr[@]}" log -r @- --no-graph -T commit_id 2>/dev/null) || parent=""
        if [ -z "$origin" ] || [ -z "$parent" ]; then
          warn "$name: can't find main@origin or a single working-copy parent, using it as it is"
          return 0
        fi
        if [ "$parent" = "$origin" ]; then
          say "$name: up to date with origin"
          return 0
        fi
        if [ -n "$(as_user "''${jjr[@]}" log -r "$origin & ::$parent" --no-graph -T commit_id 2>/dev/null)" ]; then
          say "$name: ahead of origin, using it as it is"
          return 0
        fi
        state=$(as_user "''${jjr[@]}" log -r @ --no-graph \
          -T 'if(empty && description == "", "clean", "work")' 2>/dev/null) || state=work
        if [ "$state" != clean ] ||
          [ -z "$(as_user "''${jjr[@]}" log -r "$parent & ::$origin" --no-graph -T commit_id 2>/dev/null)" ]; then
          warn "$name: behind origin's main (''${origin:0:12}), but the working copy has local work or has diverged; using it as it is"
          return 0
        fi
        if [ "$DRY_RUN" -eq 1 ]; then
          say "$name: would move the working copy to origin's main (''${origin:0:12})"
          return 0
        fi
        # A new empty working copy needs no signature yet; jj signs it once it
        # gets changes. This avoids a 1Password prompt for every switch.
        as_user "''${jjr[@]}" --config signing.behavior=drop new "$origin"
        say "$name: moved to origin's main (''${origin:0:12})"
      else
        if ! as_user ${timeout} 30 ${git} -C "$dir" fetch --quiet 2>/dev/null; then
          warn "$name: fetch failed or timed out (offline? 1Password not approved?), using it as it is"
          return 0
        fi
        if ! as_user ${git} -C "$dir" symbolic-ref -q HEAD >/dev/null ||
          [ -n "$(as_user ${git} -C "$dir" status --porcelain)" ]; then
          warn "$name: has local changes or no branch checked out, using it as it is"
          return 0
        fi
        if [ "$DRY_RUN" -eq 1 ]; then
          say "$name: would fast-forward to its upstream"
          return 0
        fi
        as_user ${git} -C "$dir" merge --ff-only --quiet '@{u}' 2>/dev/null ||
          warn "$name: can't fast-forward to its upstream, using it as it is"
      fi
    }

    NIXOS_CONFIG_LOCAL=$(find_checkout nixos-config)
    NIXOS_CONFIG_PRIVATE=$(find_checkout nixos-config-private)

    if [ -z "$NIXOS_CONFIG_PRIVATE" ]; then
      echo "switch: nixos-config-private not found in ~/{''${PROJECT_ROOTS[*]}}" >&2
      exit 1
    fi

    # 1. Update both checkouts from origin.
    update_checkout "$NIXOS_CONFIG_PRIVATE"
    [ -n "$NIXOS_CONFIG_LOCAL" ] && update_checkout "$NIXOS_CONFIG_LOCAL"

    # 2. Decide whether to override the locked nixos-config with the local one.
    OVERRIDE=()
    if [ -n "$NIXOS_CONFIG_LOCAL" ] && [ -e "$NIXOS_CONFIG_LOCAL/.git" ]; then
      LOCK_COMMIT=$(${jq} -r '.nodes["nixos-config"].locked.rev // empty' "$NIXOS_CONFIG_PRIVATE/flake.lock")
      LOCAL_COMMIT=$(as_user ${git} -C "$NIXOS_CONFIG_LOCAL" rev-parse HEAD)
      DIRTY=$(as_user ${git} -C "$NIXOS_CONFIG_LOCAL" status --porcelain)
      is_ancestor() { as_user ${git} -C "$NIXOS_CONFIG_LOCAL" merge-base --is-ancestor "$1" "$2" 2>/dev/null; }
      LOCK_SHORT=''${LOCK_COMMIT:0:12}
      LOCAL_SHORT=''${LOCAL_COMMIT:0:12}

      if [ -n "$DIRTY" ]; then
        OVERRIDE=(--override-input nixos-config "path:$NIXOS_CONFIG_LOCAL")
        loud "using the local nixos-config: it has uncommitted changes (on $LOCAL_SHORT)"
        if [ -n "$LOCK_COMMIT" ] && ! is_ancestor "$LOCK_COMMIT" "$LOCAL_COMMIT"; then
          loud "  and it doesn't contain the locked commit $LOCK_SHORT, so changes in the lock may be missing"
        fi
      elif [ -z "$LOCK_COMMIT" ]; then
        warn "no locked nixos-config revision in flake.lock, building without override"
      elif [ "$LOCAL_COMMIT" = "$LOCK_COMMIT" ]; then
        say "local nixos-config matches the lock ($LOCK_SHORT)"
      elif is_ancestor "$LOCK_COMMIT" "$LOCAL_COMMIT"; then
        OVERRIDE=(--override-input nixos-config "path:$NIXOS_CONFIG_LOCAL")
        loud "using the local nixos-config: $LOCAL_SHORT is ahead of the lock ($LOCK_SHORT)"
      elif is_ancestor "$LOCAL_COMMIT" "$LOCK_COMMIT"; then
        warn "local nixos-config ($LOCAL_SHORT) is behind the lock ($LOCK_SHORT), using the lock"
      else
        OVERRIDE=(--override-input nixos-config "path:$NIXOS_CONFIG_LOCAL")
        loud "using the local nixos-config ($LOCAL_SHORT): it has diverged from the lock ($LOCK_SHORT) or the lock's commit isn't in it"
        loud "  changes only in the lock are missing from this build"
      fi
    else
      say "no local nixos-config checkout, using the lock"
    fi

    # 3. Build as the calling user, show what changes, then activate as root:
    #    the same steps `darwin-rebuild switch` and `nixos-rebuild switch` take,
    #    but only with code from the lock. (`nix run nix-darwin` would fetch
    #    darwin-rebuild from nix-darwin's master branch and run it as root.)
    TARGET="path:$NIXOS_CONFIG_PRIVATE#${
      if pkgs.stdenv.hostPlatform.isDarwin then
        "darwinConfigurations.$HOST.system"
      else
        "nixosConfigurations.$HOST.config.system.build.toplevel"
    }"
    # Absolute paths, so they don't depend on sudo's PATH.
    NIX=$(command -v nix)
    NIX_ENV=$(command -v nix-env)

    # Without sudo, asks for it only now, to activate. -H gives root its own
    # HOME, which Nix wants.
    as_root() {
      if [ "$IS_ROOT" -eq 1 ]; then
        "$@"
      elif [ -t 3 ]; then
        # Let sudo emit blocked only if it actually prompts. Never retry
        # an activation command to discover whether it needed a password.
        sudo -H -p "$(status_sequence blocked "$HOST: enter your sudo password" auth)[sudo] password for %p: " "$@"
      else
        sudo -H "$@"
      fi
    }

    if [ "$DRY_RUN" -eq 1 ]; then
      RESULT="$HOST: dry run finished"
      say "would build $TARGET ''${OVERRIDE[*]}, show the diff and activate it"
      exit 0
    fi

    # The out-link is the new system's GC root until the system profile points
    # at it, so the automatic GC can't delete it during the diff or while sudo
    # waits for a password.
    LINK_DIR=$(as_user mktemp -d)

    # rom draws the build from Nix's internal-JSON log. Determinate Nix adds
    # tracing records (types 10113 and 10114) that rom ignores with a warning,
    # so they're dropped first. The out-link gives the built path, since the
    # pipe takes Nix's output. tee hands a copy of the log (fd 4) to the
    # progress reports, and -p keeps the build going should those die.
    build() {
      local code=0
      if [ -t 3 ]; then
        exec 4> >(exec ${jq} -nRj --unbuffered --arg host "$HOST" -f ${buildProgress} >&3 2>/dev/null)
        PROGRESS_PID=$!
      else
        exec 4>/dev/null
      fi
      as_user "$NIX" build --log-format internal-json --out-link "$LINK_DIR/system" "$TARGET" "''${OVERRIDE[@]}" 2>&1 4>&- |
        ${pkgs.gnugrep}/bin/grep --line-buffered -v '"type":1011[34][,}]' 4>&- |
        ${pkgs.coreutils}/bin/tee -p /dev/fd/4 |
        ${pkgs.rom}/bin/rom 4>&- || code=$?
      stop_progress
      return "$code"
    }

    # Nix reports no progress while it evaluates, so this stays until it builds
    # or downloads something.
    step evaluating
    say "building $TARGET..."
    STEP=building
    build
    OUT=$(${readlink} -e "$LINK_DIR/system")
    CURRENT=$(${readlink} -e /run/current-system 2>/dev/null) || CURRENT=""
    if [ "$CURRENT" != "$OUT" ]; then
      if [ -n "$CURRENT" ]; then
        step "comparing with the running system"
        ${pkgs.dix}/bin/dix diff "$CURRENT" "$OUT" || warn "dix diff failed"
      fi
    elif [ "$YES" -eq 0 ]; then
      RESULT="$HOST: unchanged, activation skipped"
      say "this machine already runs $OUT"
      if [ ! -t 0 ]; then
        say "not activating it again (pass --yes to)"
        exit 0
      fi
      report blocked "$HOST: unchanged, activate it again?" permission
      read -r -p "Activate it again? [y/N] " answer || answer=""
      case "$answer" in
        [yY] | [yY][eE][sS]) ;;
        *)
          say "not activated"
          exit 0
          ;;
      esac
    fi
    step "setting the system profile"
    say "activating $OUT..."
    as_root "$NIX_ENV" -p /nix/var/nix/profiles/system --set "$OUT"
    rm -rf "$LINK_DIR"
    LINK_DIR=""
    step activating
    ${
      if pkgs.stdenv.hostPlatform.isDarwin then
        # bash
        ''
          # Reports the steps that nix-darwin ("setting up users..."),
          # home-manager ("Activating linkGeneration") and Homebrew ("Upgrading
          # foo") print. Lines with colors are warnings and errors.
          follow_activation() {
            local line
            while IFS= read -r line; do
              line=''${line%$'\r'}
              case "$line" in
                *[[:cntrl:]]*) ;;
                *... | Activating\ * | Installing\ * | Upgrading\ * | Tapping\ *)
                  line=''${line%...}
                  report working "$HOST: ''${line,}"
                  ;;
              esac
            done
          }
          if [ -t 1 ] && [ -t 3 ]; then
            as_root "$OUT"/activate 2>&1 | ${pkgs.coreutils}/bin/tee /dev/fd/3 | follow_activation
          else
            as_root "$OUT"/activate
          fi''
      else
        # In its own systemd unit, as nixos-rebuild does, so a dropped SSH
        # connection can't stop it halfway. The unit name is nixos-rebuild's,
        # so the two can't activate at the same time. Its output isn't read for
        # steps: the reader would die with the connection, and the activation
        # with it.
        # bash
        ''
          as_root "$(command -v systemd-run)" -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER \
            --collect --no-ask-password --pipe --quiet --service-type=exec \
            --unit=nixos-rebuild-switch-to-configuration \
            "$OUT"/bin/switch-to-configuration switch

          # Rex's home-manager module keeps rex.service running across a switch
          # (X-SwitchMethod=keep-old), since restarting it ends the programs in
          # its panes, possibly this one. So say when it runs an older Rex than
          # its unit, with a restart command that suits where switch runs.
          if [ "$IS_ROOT" -eq 0 ]; then
            REX_USER=$(id -un)
            rex_systemctl() { systemctl --user "$@"; }
          elif [ -n "''${SUDO_USER:-}" ]; then
            REX_USER=$SUDO_USER
            rex_systemctl() { systemctl --user --machine="$SUDO_USER@" "$@"; }
          else
            REX_USER=""
          fi
          REX_PID=""
          if [ -n "$REX_USER" ] && rex_systemctl is-active --quiet rex.service 2>/dev/null; then
            REX_PID=$(rex_systemctl show rex.service -p MainPID --value 2>/dev/null) || REX_PID=""
          fi
          if [ -n "$REX_PID" ] && [ "$REX_PID" != 0 ]; then
            REX_RUNNING=$(readlink "/proc/$REX_PID/exe" 2>/dev/null) || REX_RUNNING=""
            # ExecStart reads "{ path=/nix/store/...-rex-VERSION/bin/rex ; argv[]=... }".
            REX_WANTED=$(rex_systemctl show rex.service -p ExecStart --value 2>/dev/null) || REX_WANTED=""
            REX_WANTED=''${REX_WANTED#*path=}
            REX_WANTED=''${REX_WANTED%% *}
            if [ -n "$REX_RUNNING" ] && [ -n "$REX_WANTED" ] && [ "$REX_RUNNING" != "$REX_WANTED" ]; then
              rex_name() { local d=''${1%/bin/rex}; d=''${d##*/}; echo "''${d#*-}"; }
              warn "rex.service still runs $(rex_name "$REX_RUNNING"), not $(rex_name "$REX_WANTED")."
              warn "  Restarting it ends the programs in this host's Rex panes; they come back with new shells."
              if [ "$IS_ROOT" -eq 1 ]; then
                REX_CMD="systemctl --user --machine=$REX_USER@"
                REX_RUN="systemd-run --user --machine=$REX_USER@"
              else
                REX_CMD="systemctl --user"
                REX_RUN="systemd-run --user"
              fi
              if [[ $(</proc/self/cgroup) == */rex.service/* ]]; then
                # A pane of this server: a plain restart kills the shell that
                # runs it, so hand the restart to the user's systemd instead.
                warn "  This shell is a pane of that server, so it ends too. When you're ready, run:"
                warn "    $REX_RUN --on-active=5s $(command -v systemctl) --user restart rex.service"
              else
                warn "  This shell isn't in one of its panes. When nothing there needs to keep running, run:"
                warn "    $REX_CMD restart rex.service"
              fi
            fi
          fi''
    }
    RESULT="$HOST: activated"
  ''
