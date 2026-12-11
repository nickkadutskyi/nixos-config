#!/usr/bin/env bash
# Installs this machine's age keys for sops, derived from SSH keys in 1Password,
# into ~/.config/sops/age/keys.txt (where sops-nix and the sops CLI read them).
#
#   ./init-age.sh [--ssh DEST] [--machine-only] [--dry-run] [HOSTNAME]
#
# Keys (Ed25519 SSH keys, converted with ssh-to-age):
#   personal  vault "Personal-Machine", item "Personal-Machine". Every personal
#             machine has it; it decrypts the secrets they share.
#   machine   vault "<HOSTNAME>", item "<HOSTNAME>". Decrypts secrets for this
#             machine only.
#
#   --ssh DEST      install on another machine over SSH (1Password approves
#                   here; give HOSTNAME, or it is read from DEST)
#   --machine-only  only the machine key, for machines that aren't personal
#                   (e.g. a server)
#   --dry-run       read and check everything, but don't write keys.txt
#   HOSTNAME        defaults to this machine's (macOS LocalHostName)
#
# INIT_AGE_SSH overrides the ssh command for --ssh, with any options, e.g.
#   INIT_AGE_SSH="ssh -p 2222 -o StrictHostKeyChecking=no" ./init-age.sh --ssh ...
#
# Other keys already in keys.txt are kept. Needs op (signed in, e.g. through
# the 1Password app's CLI integration), ssh-to-age and age-keygen; on a fresh
# machine: nix shell nixpkgs#_1password-cli nixpkgs#ssh-to-age nixpkgs#age
set -euo pipefail

PERSONAL_VAULT=Personal-Machine
KEYS_DIR='.config/sops/age'
KEYS_FILE="$KEYS_DIR/keys.txt"

DEST=""
MACHINE_ONLY=0
DRY_RUN=0
HOST=""
while [ $# -gt 0 ]; do
  case "$1" in
    --ssh) DEST=${2:?--ssh needs a destination}; shift 2 ;;
    --machine-only) MACHINE_ONLY=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h | --help) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p;}' "$0"; exit 0 ;;
    -*) echo "unknown option: $1" >&2; exit 2 ;;
    *) HOST=$1; shift ;;
  esac
done

if [ -t 2 ]; then RED=$'\033[0;31m' YELLOW=$'\033[1;33m' GREEN=$'\033[0;32m' NC=$'\033[0m'; else RED="" YELLOW="" GREEN="" NC=""; fi
say() { echo "${GREEN}init-age:${NC} $*" >&2; }
warn() { echo "${YELLOW}init-age: $*${NC}" >&2; }
die() { echo "${RED}init-age: $*${NC}" >&2; exit 1; }

for cmd in op ssh-to-age age-keygen; do
  command -v "$cmd" >/dev/null || die "$cmd not found; run: nix shell nixpkgs#_1password-cli nixpkgs#ssh-to-age nixpkgs#age"
done

# Runs a command on the target machine (here, or DEST over SSH).
# The command runs in the target's shell, so ~ means the target's home there.
# INIT_AGE_SSH is a command line with options, so it's split on purpose.
# shellcheck disable=SC2029,SC2086
on_target() {
  if [ -n "$DEST" ]; then ${INIT_AGE_SSH:-ssh} "$DEST" "$@"; else bash -c "$*"; fi
}

if [ -z "$HOST" ]; then
  HOST=$(on_target 'scutil --get LocalHostName 2>/dev/null || hostname -s')
fi
say "machine: $HOST${DEST:+ (over SSH: $DEST)}"

op vault list >/dev/null 2>&1 ||
  die "op isn't signed in. Open the 1Password app, enable Settings > Developer > Integrate with 1Password CLI, then run this again."

# Prints the age secret key for vault/item $1, or fails with a message.
age_secret() {
  local key
  key=$(op read "op://$1/$1/private key?ssh-format=openssh" 2>/dev/null) || return 1
  printf '%s\n' "$key" | ssh-to-age -private-key 2>/dev/null || {
    warn "the SSH key in 1Password vault \"$1\" isn't Ed25519, which ssh-to-age needs"
    return 1
  }
}

machine_vault_help() {
  cat >&2 <<EOF
${YELLOW}
  ┌─ 1Password needs a vault for this machine ─────────────────────────────
  │ 1. Create a vault named exactly:      $HOST
  │ 2. In it, add an SSH Key item named:  $HOST   (Ed25519)
  │ 3. Add its public key to nixos-config as users/nick/ssh/$HOST.pub
  │ 4. Run this script again; it prints the machine's age key to add to
  │    nixos-config's .sops.yaml (needed only for machine-specific secrets)
  └────────────────────────────────────────────────────────────────────────
${NC}
EOF
}

NEW=""
PUBS=()

if [ "$MACHINE_ONLY" -eq 0 ]; then
  personal=$(age_secret "$PERSONAL_VAULT") ||
    die "can't read the SSH key from 1Password vault \"$PERSONAL_VAULT\" (item \"$PERSONAL_VAULT\"); every personal machine needs it"
  ppub=$(printf '%s\n' "$personal" | age-keygen -y)
  NEW+="# personal ($PERSONAL_VAULT): secrets shared by personal machines"$'\n'"# public key: $ppub"$'\n'"$personal"$'\n'
  PUBS+=("personal: $ppub")
fi

MISSING_MACHINE=0
if machine=$(age_secret "$HOST"); then
  mpub=$(printf '%s\n' "$machine" | age-keygen -y)
  NEW+="# machine ($HOST): secrets for this machine only"$'\n'"# public key: $mpub"$'\n'"$machine"$'\n'
  PUBS+=("machine:  $mpub")
else
  MISSING_MACHINE=1
  machine_vault_help
  [ "$MACHINE_ONLY" -eq 1 ] && die "no machine key, so nothing to install"
  warn "continuing with the personal key only; machine-specific secrets won't decrypt until the vault exists"
fi

# Keep any other keys already installed.
existing=$(on_target "cat ~/$KEYS_FILE 2>/dev/null" || true)
kept=0
while IFS= read -r line; do
  case "$line" in
    AGE-SECRET-KEY-*)
      if ! grep -qxF "$line" <<<"$NEW"; then
        [ "$kept" -eq 0 ] && NEW+="# kept from the previous keys.txt"$'\n'
        NEW+="$line"$'\n'
        kept=$((kept + 1))
      fi
      ;;
  esac
done <<<"$existing"
[ "$kept" -gt 0 ] && say "kept $kept other key(s) already in keys.txt"

if [ "$NEW" = "$existing"$'\n' ] || [ "$NEW" = "$existing" ]; then
  say "keys.txt is already up to date (home/$KEYS_FILE)"
elif [ "$DRY_RUN" -eq 1 ]; then
  say "dry run: would write home/$KEYS_FILE"
else
  printf '%s' "$NEW" | on_target "umask 077 && mkdir -p ~/$KEYS_DIR && chmod 700 ~/$KEYS_DIR && cat > ~/$KEYS_FILE.new && mv ~/$KEYS_FILE.new ~/$KEYS_FILE"
  say "wrote home/$KEYS_FILE"
fi

say "age public keys (recipients):"
for p in "${PUBS[@]}"; do echo "  $p" >&2; done

SOPS_YAML="$(cd "$(dirname "$0")" && pwd)/../nixos-config-private/.sops.yaml"
if [ -f "$SOPS_YAML" ]; then
  for p in "${PUBS[@]}"; do
    grep -qF "${p##* }" "$SOPS_YAML" || warn "${p%%:*} key ${p##* } isn't in .sops.yaml yet: add it as a recipient, then run sops updatekeys"
  done
fi
[ "$MISSING_MACHINE" -eq 1 ] && warn "reminder: create the 1Password vault \"$HOST\" with an SSH key \"$HOST\" (see above)"
exit 0
