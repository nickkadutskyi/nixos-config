{ pkgs }:
# Keeps nixos-config-private's SOPS policy in line with its recipient registry,
# run as `sops-enroll --sync` or `sops-enroll --check` from that repository
# (or with it in ~/Developer or ~/.config). Without a mode, enroll the local
# personal machine from the private checkout. --new stages a replacement in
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
let
  age = "${pkgs.age}/bin/age";
  git = "${pkgs.git}/bin/git";
  yq = "${pkgs.yq-go}/bin/yq";
  edit = "${pkgs.sops-edit}/bin/sops-edit";
  machineKey = pkgs.writeShellScript "sops-machine-key" ''
    set -euo pipefail
    umask 077
    export PATH=${pkgs.coreutils}/bin
    dir=/var/lib/sops-nix
    key=$dir/key.txt
    [ "$1" != new ] || key+=.new
    if [ ! -e "$dir" ]; then
      mkdir -m 700 "$dir"
    fi
    [[ -d $dir && ! -L $dir && $(stat -c %u:%a "$dir") == 0:700 ]] || exit 1
    ${pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
      if [[ $(/usr/bin/tmutil isexcluded "$dir") != "[Excluded]"* ]]; then
        /usr/bin/tmutil addexclusion "$dir" >&2
        [[ $(/usr/bin/tmutil isexcluded "$dir") == "[Excluded]"* ]] || exit 1
      fi
    ''}
    if [[ ! -e $key && ! -L $key ]]; then
      if [ "$2" = registered ] && [ "$1" != new ]; then
        echo "Missing registered key; use --new to stage a replacement" >&2
        exit 1
      fi
      tmp=$(mktemp "$dir/.key.XXXXXXXX")
      trap 'rm -f "$tmp"' EXIT
      ${age}-keygen -pq >"$tmp" 2>/dev/null
      ln -T "$tmp" "$key"
      rm "$tmp"
    fi
    [[ -f $key && ! -L $key && $(stat -c %u:%a:%h "$key") == 0:600:1 ]] || exit 1
    ${age}-keygen -y "$key"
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
      echo "usage: sops-enroll [--new | --sync | --check] [--yes]" >&2
      exit 2
    }
    MODE=""
    YES=0
    while [ $# -gt 0 ]; do
      case "$1" in
        --sync | --check | --new) [ -z "$MODE" ] || usage; MODE=''${1#--} ;;
        -y | --yes) YES=1 ;;
        *) usage ;;
      esac
      shift
    done
    MODE=''${MODE:-enroll}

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

    if [[ $MODE == enroll || $MODE == new ]]; then
      [ "$EUID" -ne 0 ] || die "run as yourself; enrollment asks for sudo"
      [[ $(${git} remote get-url origin) == git@github.com:nickkadutskyi/nixos-config-private.git ]] || die "unexpected private origin"
      host=$(hostname)
      [[ $host =~ ^[A-Za-z0-9_-]+$ ]] || die "unexpected hostname"
      ${pkgs.lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''
        [[ $(/usr/sbin/scutil --get LocalHostName) == "$host" ]] || die "LocalHostName mismatch"
      ''}
      grep -F -A1 "Configurations.$host = mkSystem \"$host\"" flake.nix | grep -Fq 'roles = [ "personal" ];' || die "$host isn't a personal machine in flake.nix"
      umask 077
      snapshot() {
        [ -z "$(find secrets -type l -print)" ] && [ ! -L .sops.yaml ] || die "unexpected symlink"
        find secrets .sops.yaml -type f -exec ${pkgs.coreutils}/bin/sha256sum {} + | sort
      }
      initial=$(snapshot)
      "$0" --check
      entry=$REG/personal/$host
      state=unregistered
      [ ! -f "$entry" ] || state=registered
      say "checking 1Password admin access before enrolling $host"
      files=(secrets/personal/*)
      if [ -d "secrets/$host" ]; then files+=("secrets/$host"/*); fi
      declare -A before=()
      for f in "''${files[@]}"; do
        before[$f]=$(${edit} decrypt "$f" | ${pkgs.coreutils}/bin/sha256sum)
      done
      recipient=$(sudo ${machineKey} "$MODE" "$state") || die "check sudo, key ownership, permissions and backup exclusion"
      [[ $recipient =~ ^age1pq1[a-z0-9]+$ ]] || die "expected one PQ recipient"
      key=/var/lib/sops-nix/key.txt
      if [ "$MODE" = new ]; then
        key+=.new
      elif [ "$state" = registered ]; then
        grep -Fxq "$recipient" "$entry" || die "key mismatch; use --new to stage a replacement"
      fi

      # Test a copy of the ciphertext first. A cancelled update or a failed
      # decryption must leave the existing registry and policy usable.
      stage=$(mktemp -d)
      trap 'rm -rf "$stage"' EXIT
      if [ "$state" = unregistered ] || [ "$MODE" = new ]; then
        cp -R secrets .sops.yaml "$stage/"
        cd "$stage"
        ${git} init -q
        mkdir -p "$REG/personal"
        printf '%s\n' "$recipient" >"$entry"
        "$0" --sync --yes
        for f in "''${files[@]}"; do
          ${edit} updatekeys -y "$f" 2>&1 | cut -c1-120
          after=$(${edit} decrypt "$f" | ${pkgs.coreutils}/bin/sha256sum)
          [ "$after" = "''${before[$f]}" ] || die "$f changed plaintext"
        done
        "$0" --check
      fi
      for f in secrets/*/*; do
        [[ $f != secrets/recipients/* ]] || continue
        allowed=no
        [[ $f != secrets/personal/* && $f != secrets/"$host"/* ]] || allowed=yes
        result=no
        if (cd / && sudo ${pkgs.coreutils}/bin/env -i HOME=/dev/null XDG_CONFIG_HOME=/dev/null \
          SOPS_AGE_KEY_FILE="$key" SOPS_AGE_SSH_PRIVATE_KEY_FILE=/dev/null \
          ${pkgs.sops}/bin/sops decrypt --input-type "''${f##*.}" --output-type "''${f##*.}") <"$f" >/dev/null 2>"$stage/error"; then
          result=yes
        else
          grep -q 'Failed to get the data key' "$stage/error" || die "could not test $f"
        fi
        [ "$result" = "$allowed" ] || die "unexpected access to $f"
        say "$host decrypts $f: $result"
      done
      if [ "$MODE" = new ]; then
        say "verified $key; live key and checkout unchanged"
        exit 0
      fi
      if [ "$state" = registered ]; then
        say "$host already enrolled"
        exit 0
      fi
      if [ "$YES" -eq 0 ]; then
        read -r -p "Apply these changes to $ROOT? [y/N] " answer </dev/tty
        [[ $answer == [yY]* ]] || die "checkout unchanged"
      fi
      cd "$ROOT"
      [ "$(snapshot)" = "$initial" ] || die "checkout changed during enrollment; retry"
      mkdir -p "$REG/personal"
      for f in "$entry" .sops.yaml "''${files[@]}"; do cp "$stage/$f" "$f"; done
      "$0" --check
      say "review the private changes before publishing"
      exit 0
    fi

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
