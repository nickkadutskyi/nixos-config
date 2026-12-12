{ pkgs }:
# Keeps nixos-config-private's SOPS policy in line with its recipient registry,
# run as `sops-enroll --sync` or `sops-enroll --check` from that repository
# (or with it in ~/Developer or ~/.config). Without a mode, enroll the local
# personal machine from the private checkout. Use --ssh mba1 Nicks-MacBook-Air-1
# for a remote machine with the pinned tools. Use --server --ssh x2400
# Server-ThinkPad-x240-0 to grant only server access. --new stages a replacement in
# key.txt.new for review, without changing the live key or checkout.
#
# The registry is secrets/recipients/, one age recipient per line; `#` starts
# a comment, and a comment after a key goes above it in .sops.yaml:
#   admin                the admin key (1Password: op://Admin/sops-admin)
#   personal/<Hostname>  a personal machine's key: secrets/personal/ and
#                        secrets/<Hostname>/
#   server/<Hostname>    a server's key: secrets/<Hostname>/ only
#   legacy/<dir>         temporary extra recipients of secrets/<dir>/, kept
#                        until every machine uses its own key
# .sops.yaml lists every key once under `keys:`, named (as a YAML anchor)
# after its file: admin or <Hostname>. A legacy key is named legacy-<the
# first word of its comment>. The rules refer to keys by these names, and so
# does sops-enroll's output. Every rule includes admin. Files go in
# secrets/<dir>/*.yaml or *.json; any other file under secrets/ is an error.
#
#   --sync   rewrites .sops.yaml from the registry after showing, per file,
#            whose access changes (asks first; --yes skips the question).
#            Run `sops-edit updatekeys -y <file>` for the files it lists.
#   --check  fails when .sops.yaml differs from the registry, a recipient is
#            malformed or used twice, a file is outside the rules, or a file's
#            recipients differ from its rule. Needs no private key.
#   --recover  rolls back a checkout update interrupted before its final check.
let
  age = "${pkgs.age}/bin/age";
  git = "${pkgs.git}/bin/git";
  yq = "${pkgs.yq-go}/bin/yq";
  edit = "${pkgs.sops-edit}/bin/sops-edit";
  machineKey = tools: ''
    set -euo pipefail
    umask 077
    export PATH=${tools.coreutils}/bin
    dir=/var/lib/sops-nix
    key=$dir/key.txt
    [ "$1" != new ] || key+=.new
    if [ ! -e "$dir" ]; then
      mkdir -m 700 "$dir"
    fi
    [[ -d $dir && ! -L $dir && $(stat -c %u:%a "$dir") == 0:700 ]] || exit 1
    ${pkgs.lib.optionalString tools.stdenv.hostPlatform.isDarwin ''
      if [[ $(/usr/bin/tmutil isexcluded "$dir") != "[Excluded]"* ]]; then
        /usr/bin/tmutil addexclusion "$dir" >&2
        [[ $(/usr/bin/tmutil isexcluded "$dir") == "[Excluded]"* ]] || exit 1
      fi
    ''}
    if [[ ! -e $key && ! -L $key ]]; then
      tmp=$(mktemp "$dir/.key.XXXXXXXX")
      trap 'rm -f "$tmp"' EXIT
      ${tools.age}/bin/age-keygen -pq >"$tmp" 2>/dev/null
      ln -T "$tmp" "$key"
      rm "$tmp"
    fi
    [[ -f $key && ! -L $key && $(stat -c %u:%a:%h "$key") == 0:600:1 ]] || exit 1
    ${tools.age}/bin/age-keygen -y "$key"
  '';
  # Run as the login user on the target. Only SOPS needs root, and neither
  # its plaintext nor its diagnostics travel back over SSH.
  verifyAccess = tools: ''
    set -euo pipefail
    host=$1
    key=$2
    role=$3
    error=$(mktemp)
    trap 'rm -f "$error"' EXIT
    sudo -v
    [[ $(sudo -n ${tools.coreutils}/bin/stat -c %u:%a /var/lib/sops-nix) == 0:700 ]] || exit 1
    [[ $(sudo -n ${tools.coreutils}/bin/stat -c %u:%a:%h "$key") == 0:600:1 ]] || exit 1
    actual=$(sudo -n ${tools.age}/bin/age-keygen -y "$key")
    if [ "$actual" != "$4" ]; then
      echo "key mismatch on $host; use --new to stage a replacement" >&2
      exit 1
    fi
    for f in secrets/*/*; do
      [[ $f != secrets/recipients/* ]] || continue
      [ -f "$f" ] || exit 1
      allowed=no
      if [[ $f == secrets/"$host"/* || ( $role == personal && $f == secrets/personal/* ) ]]; then
        allowed=yes
      fi
      result=no
      if (cd / && sudo -n ${tools.coreutils}/bin/env -i HOME=/dev/null XDG_CONFIG_HOME=/dev/null \
        SOPS_AGE_KEY_FILE="$key" SOPS_AGE_SSH_PRIVATE_KEY_FILE=/dev/null \
        ${tools.sops}/bin/sops decrypt --input-type "''${f##*.}" --output-type "''${f##*.}") <"$f" >/dev/null 2>"$error"; then
        result=yes
      elif ! grep -q 'Failed to get the data key' "$error"; then
        echo "could not test $f" >&2
        exit 1
      fi
      echo "sops-enroll: $host decrypts $f: $result"
      [ "$result" = "$allowed" ] || exit 1
    done
  '';
  # A Mac needs the pinned Linux store paths, not their closures. Check the
  # executables on the target before asking for admin access or sudo.
  remoteTools =
    system:
    let
      tools = if system == pkgs.stdenv.hostPlatform.system then pkgs else import pkgs.path { inherit system; };
      remotePath = builtins.unsafeDiscardStringContext;
    in
    assert pkgs.lib.versionAtLeast tools.age.version "1.3";
    assert pkgs.lib.versionAtLeast tools.sops.version "3.12.1";
    ''
      shell=${remotePath tools.runtimeShell}
      setup=${pkgs.writeText "sops-machine-key-${system}" (remotePath (machineKey tools))}
      verify=${pkgs.writeText "sops-verify-access-${system}" (remotePath (verifyAccess tools))}
      remote -T 'test -x ${remotePath tools.runtimeShell} && test -x ${remotePath "${tools.age}/bin/age-keygen"} && test -x ${remotePath "${tools.coreutils}/bin/env"} && test -x ${remotePath "${tools.sops}/bin/sops"}' ||
        die "check pinned tools on $target ($host)"
    '';
in
assert pkgs.lib.versionAtLeast pkgs.age.version "1.3";
assert pkgs.lib.versionAtLeast pkgs.sops.version "3.12.1";
pkgs.writeShellScriptBin "sops-enroll"
  # bash
  ''
    set -euo pipefail
    # Same rule order, and so the same .sops.yaml, on every machine.
    export LC_ALL=C

    usage() {
      echo "usage: sops-enroll [--new] [--server] [--ssh alias hostname] [--yes] | --sync [--yes] | --check | --recover" >&2
      exit 2
    }
    MODE=""
    YES=0
    target=""
    role=personal
    while [ $# -gt 0 ]; do
      case "$1" in
        --sync | --check | --new | --recover) [ -z "$MODE" ] || usage; MODE=''${1#--} ;;
        --server) role=server ;;
        --ssh)
          [[ $# -ge 3 && -z $target && $2 =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*$ && $3 =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || usage
          target=$2
          host=$3
          shift 2 ;;
        -y | --yes) YES=1 ;;
        *) usage ;;
      esac
      shift
    done
    MODE=''${MODE:-enroll}
    [[ ( -z $target && $role == personal ) || $MODE == enroll || $MODE == new ]] || usage

    RED='\033[0;31m'
    GREEN='\033[0;32m'
    NC='\033[0m'
    say() { echo -e "''${GREEN}sops-enroll:''${NC} $*"; }
    ERRORS=0
    err() {
      echo -e "''${RED}sops-enroll: $*''${NC}" >&2
      ERRORS=$((ERRORS + 1))
    }
    die() {
      echo -e "''${RED}sops-enroll: $*''${NC}" >&2
      exit 1
    }

    ROOT=$(${git} rev-parse --show-toplevel 2>/dev/null || true)
    if [ -z "$ROOT" ] || [ ! -d "$ROOT/secrets/recipients" ]; then
      [[ $MODE == sync || $MODE == check ]] || die "run enrollment in nixos-config-private"
      ROOT=""
      for r in Developer .config; do
        if [ -d "$HOME/$r/nixos-config-private/secrets/recipients" ]; then
          ROOT=$HOME/$r/nixos-config-private
          break
        fi
      done
    fi
    [ -n "$ROOT" ] || die "run this in nixos-config-private (no secrets/recipients/ found)"
    cd "$ROOT"
    REG=secrets/recipients

    # Keep the pre-enrollment versions (including uncommitted edits) out of
    # the worktree. Only restore a path if it still matches what we wrote.
    journal=$(${git} rev-parse --absolute-git-dir)/sops-enroll
    replace() {
      cp -p "$1" "$journal/replacement"
      ${pkgs.coreutils}/bin/mv -fT "$journal/replacement" "$2"
    }
    rollback() {
      local f
      if [ -f "$journal/ready" ]; then
        while IFS= read -r -d "" f; do
          if [ -f "$journal/old/$f" ]; then
            cmp -s "$journal/old/$f" "$f" && continue
          elif [ ! -e "$f" ]; then
            continue
          fi
          cmp -s "$journal/new/$f" "$f" || die "$f changed separately; reconcile it with $journal before retrying --recover"
          if [ -f "$journal/old/$f" ]; then
            replace "$journal/old/$f" "$f"
          else
            rm "$f"
          fi
        done <"$journal/ready"
      fi
      rm -rf "$journal"
      say "restored the pre-enrollment checkout"
    }
    if [ "$MODE" = recover ]; then
      [ -d "$journal" ] || die "no interrupted enrollment"
      if [ -f "$journal/pid" ] && kill -0 "$(cat "$journal/pid")" 2>/dev/null; then
        die "enrollment is still running"
      fi
      rollback
      exit 0
    fi
    [[ $MODE == check || ! -e $journal ]] || die "enrollment in progress or interrupted; use --recover if interrupted"

    enroll() {
      [ "$EUID" -ne 0 ] || die "run as yourself; enrollment asks for sudo"
      [[ $(${git} remote get-url origin) == git@github.com:nickkadutskyi/nixos-config-private.git ]] || die "unexpected private origin"
      if [ -n "$target" ]; then
        sshTarget=(ssh -a -S none -o ControlMaster=no -o StrictHostKeyChecking=yes -o ClearAllForwardings=yes)
        guard="test \"\$(hostname)\" = '$host'"
        remote() {
          "''${sshTarget[@]}" "$1" "$target" "$guard && $2"
        }
        platform=$(remote -T 'uname -sm') || die "check SSH trust and hostname on $target ($host)"
        case "$platform" in
          'Darwin arm64')
            guard+=" && test \"\$(/usr/sbin/scutil --get LocalHostName)\" = '$host'"
            ${remoteTools "aarch64-darwin"}
            ;;
          'Linux x86_64')
            ${remoteTools "x86_64-linux"}
            ;;
          *) die "unsupported target: $platform" ;;
        esac
      else
        host=$(hostname)
        ${pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
          [[ $(/usr/sbin/scutil --get LocalHostName) == "$host" ]] || die "LocalHostName mismatch"
        ''}
      fi
      [[ $host =~ ^[A-Za-z0-9_-]+$ ]] || die "unexpected hostname"
      # Evaluate only the arguments to mkSystem, without building systems or
      # resolving flake inputs. Require the declared machine name to match too.
      declared=$(nix eval --raw --file flake.nix --apply 'flake: let
        inputs = builtins.mapAttrs (_: _: {}) (builtins.functionArgs flake.outputs);
        outputs = flake.outputs (inputs // {
          nixos-config.mkSystem = name: args: { inherit name; inherit (args) roles; };
        });
        machines = (outputs.nixosConfigurations or {}) // (outputs.darwinConfigurations or {});
        host = "'"$host"'";
        machine = builtins.getAttr host machines;
      in assert machine.name == host; builtins.concatStringsSep " " machine.roles')
      [ "$declared" = "$role" ] || die "$host doesn't have the $role role in flake.nix"
      umask 077
      snapshot() {
        [ -z "$(find secrets -type l -print)" ] && [ ! -L .sops.yaml ] || die "unexpected symlink"
        find secrets .sops.yaml flake.nix -type f -exec ${pkgs.coreutils}/bin/sha256sum {} + | sort
      }
      initial=$(snapshot)
      "$0" --check
      entry=$REG/$role/$host
      state=unregistered
      [ ! -f "$entry" ] || state=registered
      say "checking 1Password admin access before enrolling $host"
      files=()
      if [ "$role" = personal ]; then files+=(secrets/personal/*); fi
      if [ -d "secrets/$host" ]; then files+=("secrets/$host"/*); fi
      [ ''${#files[@]} -gt 0 ] || die "no encrypted files for $host"
      declare -A before=()
      for f in "''${files[@]}"; do
        before[$f]=$(${edit} decrypt "$f" | ${pkgs.coreutils}/bin/sha256sum)
      done
      stage=$(mktemp -d)
      trap 'rm -rf "$stage"' EXIT
      if [ -n "$target" ]; then
        # The helper scripts aren't installed until activation. Pass their
        # pinned contents as shell arguments, leaving the tty free for sudo.
        tmp=$(remote -T 'mktemp -d /tmp/sops-enroll.XXXXXXXX')
        [[ $tmp =~ ^/tmp/sops-enroll\.[a-zA-Z0-9]{8}$ ]] || die "invalid remote temporary path"
        trap 'rm -rf "$stage"; remote -T "rm -rf $tmp"' EXIT
      fi
      if [ "$state" = registered ] && [ "$MODE" != new ]; then
        recipient=''${HOSTKEY[$host]}
      elif [ -n "$target" ]; then
        say "authorize key setup on $target; access verification will ask for sudo again"
        remote -tt "cd $tmp && sudo $shell -c $(printf %q "$(cat "$setup")") machine-key $MODE >recipient"
        recipient=$(remote -T "cat $tmp/recipient")
      else
        recipient=$(sudo ${pkgs.writeShellScript "sops-machine-key" (machineKey pkgs)} "$MODE") || die "check sudo, key ownership, permissions and backup exclusion"
      fi
      [[ $recipient =~ ^age1pq1[a-z0-9]+$ ]] || die "expected one PQ recipient"
      key=/var/lib/sops-nix/key.txt
      [ "$MODE" != new ] || key+=.new

      # Test a copy of the ciphertext first. A cancelled update or a failed
      # decryption must leave the existing registry and policy usable.
      if [ "$state" = unregistered ] || [ "$MODE" = new ]; then
        cp -R secrets .sops.yaml "$stage/"
        cd "$stage"
        ${git} init -q
        mkdir -p "$REG/$role"
        printf '%s\n' "$recipient" >"$entry"
        "$0" --sync --yes
        for f in "''${files[@]}"; do
          ${edit} updatekeys -y "$f" 2>&1 | cut -c1-120
          after=$(${edit} decrypt "$f" | ${pkgs.coreutils}/bin/sha256sum)
          [ "$after" = "''${before[$f]}" ] || die "$f changed plaintext"
        done
        "$0" --check
      fi
      if [ -n "$target" ]; then
        ${git} ls-files -z --cached --others --exclude-standard -- secrets ':!secrets/recipients' |
          ${pkgs.gnutar}/bin/tar -cf - --no-recursion --null -T - | remote -T "cd $tmp && tar -xf -"
        say "authorize decryption checks on $target"
        remote -tt "cd $tmp && $shell -c $(printf %q "$(cat "$verify")") verify-access $host $key $role $recipient"
      else
        ${pkgs.writeShellScript "sops-verify-access" (verifyAccess pkgs)} "$host" "$key" "$role" "$recipient"
      fi
      if [ "$MODE" = new ]; then
        say "verified $key; live key and checkout unchanged"
        exit 0
      fi
      if [ "$state" = registered ]; then
        [ "$(snapshot)" = "$initial" ] || die "checkout changed during verification; retry"
        say "$host already enrolled"
        exit 0
      fi
      if [ "$YES" -eq 0 ]; then
        read -r -p "Apply these changes to $ROOT? [y/N] " answer </dev/tty
        [[ $answer == [yY]* ]] || die "checkout unchanged"
      fi
      cd "$ROOT"
      (
        mkdir "$journal" || die "another enrollment started"
        trap rollback EXIT
        trap 'exit 1' HUP INT TERM
        echo "$BASHPID" >"$journal/pid"
        mkdir -p "$REG/$role"
        paths=("$entry" .sops.yaml "''${files[@]}")
        for f in "''${paths[@]}"; do
          mkdir -p "$journal/old/$(dirname "$f")" "$journal/new/$(dirname "$f")"
          if [ -f "$f" ]; then cp -p "$f" "$journal/old/$f"; fi
          cp -p "$stage/$f" "$journal/new/$f"
        done
        [ "$(snapshot)" = "$initial" ] || die "checkout changed during enrollment; retry"
        printf '%s\0' "''${paths[@]}" >"$journal/ready"
        for f in "''${paths[@]}"; do replace "$journal/new/$f" "$f"; done
        "$0" --check
        rm "$journal/ready"
        trap - EXIT
        rm -rf "$journal"
      )
      say "review the private changes before publishing"
      exit 0
    }

    # PQ recipients are about 2000 characters, so show a fingerprint.
    short() { echo "''${1:0:12}…''${1: -8}"; }

    # The helpers set these globals rather than print, so errors they count
    # and names they record aren't lost in a subshell. NAME is a key's anchor
    # in .sops.yaml, NOTE its registry comment, ORDER the keys in the order
    # they were read.
    declare -A NAME=() NOTE=() NAMED=() USED=()
    ORDER=()
    KEYS=()
    KEY=""
    # Names key $1 $2 with comment $3, unless it already has a name.
    name_key() {
      [ -z "''${NAME[$1]:-}" ] || return 0
      if [[ ! $2 =~ ^[A-Za-z0-9_.-]+$ ]]; then
        err "$2 can't name a key: use letters, digits, ., _ and - only"
      elif [ -n "''${NAMED[$2]:-}" ]; then
        err "two different keys are both named $2"
      fi
      NAME[$1]=$2
      NAMED[$2]=$1
      NOTE[$1]=$3
      ORDER+=("$1")
    }
    # Reads the recipients in registry file $1 into KEYS, checking each, and
    # names them $2, or in a legacy file ($2 empty) legacy-<the first word of
    # the key's comment>.
    read_keys() {
      local line key note name n=0
      KEYS=()
      while IFS= read -r line || [ -n "$line" ]; do
        key=''${line%%#*}
        key=''${key//[[:space:]]/}
        [ -n "$key" ] || continue
        n=$((n + 1))
        note=""
        if [[ $line == *"#"* ]]; then
          note=''${line#*#}
          note=''${note#"''${note%%[![:space:]]*}"}
          note=''${note%"''${note##*[![:space:]]}"}
        fi
        if ! printf "" | ${age} -r "$key" >/dev/null 2>&1; then
          err "$1: not an age recipient: $(short "$key")"
          continue
        fi
        name=$2
        if [ -z "$name" ]; then
          name=''${note%% *}
          name=legacy-''${name:-$(basename "$1")-$n}
        fi
        KEYS+=("$key")
        name_key "$key" "$name" "$note"
      done <"$1"
    }
    # Reads registry file $1, which must hold exactly one key, into KEY, which
    # stays empty on error, and names it $2. A key belongs to one admin or
    # machine only.
    one_key() {
      KEY=""
      read_keys "$1" "$2"
      if [ ''${#KEYS[@]} -ne 1 ]; then
        err "$1 must hold exactly one recipient"
      elif [ -n "''${USED[''${KEYS[0]}]:-}" ]; then
        err "$1 and ''${USED[''${KEYS[0]}]} have the same key $(short "''${KEYS[0]}")"
      else
        KEY=''${KEYS[0]}
        USED[$KEY]=$1
      fi
    }

    [ -f "$REG/admin" ] || die "$REG/admin is missing"
    one_key "$REG/admin" admin
    ADMIN=$KEY
    [ -n "$ADMIN" ] || die "fix $REG/admin first"

    declare -A HOSTKEY=() RULE=()
    PERSONAL=()
    for kind in personal server; do
      for f in "$REG/$kind"/*; do
        [ -f "$f" ] || continue
        h=$(basename "$f")
        if [ -n "''${HOSTKEY[$h]:-}" ]; then
          err "$h is both a personal machine and a server"
          continue
        fi
        one_key "$f" "$h"
        k=$KEY
        [ -n "$k" ] || continue
        HOSTKEY[$h]=$k
        RULE[$h]="$ADMIN"$'\n'"$k"
        [ "$kind" = personal ] && PERSONAL+=("$k")
      done
    done
    if [ -n "''${HOSTKEY[personal]:-}" ]; then
      err "personal is reserved for secrets/personal/, not a hostname"
    fi
    if [[ $MODE == enroll || $MODE == new ]]; then
      enroll
    fi
    RULE[personal]=$(printf '%s\n' "$ADMIN" "''${PERSONAL[@]}")

    for f in "$REG"/legacy/*; do
      [ -f "$f" ] || continue
      d=$(basename "$f")
      read_keys "$f" ""
      if [ ''${#KEYS[@]} -eq 0 ]; then
        err "$f lists no recipients"
        continue
      fi
      if [ -n "$(printf '%s\n' "''${KEYS[@]}" | sort | uniq -d)" ]; then
        err "$f lists a recipient twice"
      fi
      for k in "''${KEYS[@]}"; do
        [ -z "''${USED[$k]:-}" ] || err "$f repeats the key of ''${USED[$k]}"
      done
      if [ "$d" != personal ] && [ -z "''${HOSTKEY[$d]:-}" ]; then
        # A machine not enrolled yet: admin and its legacy recipients.
        RULE[$d]=$ADMIN
      fi
      RULE[$d]+=$'\n'"$(printf '%s\n' "''${KEYS[@]}")"
    done
    # secrets/personal/ needs a reader besides admin.
    if [ "$(printf '%s\n' "''${RULE[personal]}" | grep -c .)" -eq 1 ]; then
      unset 'RULE[personal]'
    fi

    # The policy: every key once, named, with its registry comment; then the
    # rules, sorted by directory (personal first, then hostnames), which refer
    # to keys by name.
    DIRS=$(printf '%s\n' "''${!RULE[@]}" | sort | awk '$0 == "personal" { print; next } { rest = rest $0 "\n" } END { printf "%s", rest }')
    POLICY="# Generated by \`sops-enroll --sync\` from secrets/recipients/ (see sops-enroll
    # in nixos-config's pkgs/). Edit those files and run it again instead of
    # editing this one, then run \`sops-edit updatekeys -y <file>\` for each file
    # whose recipients changed.
    keys:
    "
    for k in "''${ORDER[@]}"; do
      [ -z "''${NOTE[$k]}" ] || POLICY+="  # ''${NOTE[$k]}"$'\n'
      POLICY+="  - &''${NAME[$k]} $k"$'\n'
    done
    POLICY+="creation_rules:"$'\n'
    for d in $DIRS; do
      POLICY+="  - path_regex: ^secrets/$d/[^/]+\\.(yaml|json)\$"$'\n'
      POLICY+="    key_groups:"$'\n'
      POLICY+="      - age:"$'\n'
      while IFS= read -r k; do
        [ -n "$k" ] || continue
        POLICY+="          - *''${NAME[$k]}"$'\n'
      done <<<"''${RULE[$d]}"
    done

    # Compares every encrypted file with its rule.
    PENDING=()
    while IFS= read -r f; do
      rel=''${f#secrets/}
      d=''${rel%%/*}
      name=''${rel#*/}
      case "$rel" in
        recipients/*) continue ;;
      esac
      if [ "$d" = "$rel" ] || [[ $name == */* ]] || [[ ! $name =~ \.(yaml|json)$ ]] ||
        [ -z "''${RULE[$d]:-}" ]; then
        err "$f: no rule covers it (secrets/<dir>/*.yaml or *.json, with <dir> in $REG)"
        continue
      fi
      fmt=''${f##*.}
      if [ -z "$(${yq} -p "$fmt" -o yaml '.sops.mac // ""' "$f")" ]; then
        err "$f: not encrypted with sops"
        continue
      fi
      if [ -n "$(${yq} -p "$fmt" -o yaml \
        '.sops | (.pgp, .kms, .gcp_kms, .azure_kv, .hc_vault, .key_groups) | select(. != null and length > 0) | length' "$f")" ]; then
        err "$f: has recipients other than age"
      fi
      have=$(${yq} -p "$fmt" -o yaml '(.sops.age // [])[].recipient' "$f" | sort)
      want=$(printf '%s\n' "''${RULE[$d]}" | grep . | sort -u)
      [ "$have" = "$want" ] && continue
      PENDING+=("$f")
      echo "$f:"
      while IFS= read -r k; do
        [ -n "$k" ] && echo -e "  ''${GREEN}+ ''${NAME[$k]:-$(short "$k")}''${NC}"
      done < <(comm -13 <(echo "$have") <(echo "$want"))
      while IFS= read -r k; do
        [ -n "$k" ] && echo -e "  ''${RED}- ''${NAME[$k]:-unknown $(short "$k")}''${NC}"
      done < <(comm -23 <(echo "$have") <(echo "$want"))
    done < <(${git} ls-files --cached --others --exclude-standard secrets | sort)

    CURRENT=$(cat .sops.yaml 2>/dev/null || true)
    DRIFT=0
    [ "$CURRENT"$'\n' = "$POLICY" ] || DRIFT=1

    if [ "$MODE" = check ]; then
      [ "$DRIFT" -eq 0 ] || err ".sops.yaml differs from $REG (run sops-enroll --sync)"
      [ ''${#PENDING[@]} -eq 0 ] || err "''${#PENDING[@]} file(s) have other recipients than their rule (above)"
      [ "$ERRORS" -eq 0 ] || exit 1
      say "the policy and every file match $REG"
      exit 0
    fi

    [ "$ERRORS" -eq 0 ] || die "fix the errors above first; .sops.yaml is unchanged"
    if [ "$DRIFT" -eq 0 ]; then
      say ".sops.yaml already matches $REG"
    else
      say "rules after the sync:"
      for d in $DIRS; do
        names=$(while IFS= read -r k; do [ -n "$k" ] && echo "''${NAME[$k]}"; done <<<"''${RULE[$d]}" | paste -sd, - | sed 's/,/, /g')
        echo "  secrets/$d/: $names"
      done
      if [ "$YES" -eq 0 ]; then
        read -r -p "Write .sops.yaml? [y/N] " answer </dev/tty
        [[ $answer == [yY]* ]] || die "nothing written"
      fi
      printf '%s' "$POLICY" >.sops.yaml.new
      mv .sops.yaml.new .sops.yaml
      say "wrote .sops.yaml"
    fi
    if [ ''${#PENDING[@]} -gt 0 ]; then
      say "apply the changes above to the files, from $ROOT:"
      for f in "''${PENDING[@]}"; do echo "  sops-edit updatekeys -y $f"; done
    fi
  ''
