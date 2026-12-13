{ pkgs }:
# Stage 2 of a new personal machine, run as `personal-setup` (as yourself, not
# root) once Stage 1 has activated and 1Password is signed in with its SSH agent
# and CLI integration on. Safe to run again: it skips what is already done.
#
# 1. Checks that the 1Password CLI and GitHub over SSH work.
# 2. Clones nixos-config and nixos-config-private with `jj git clone
#    --colocate` into ~/Developer, or next to existing checkouts in
#    ~/.config. It never overwrites a checkout, and stops when the two roots
#    both hold one.
# 3. Enrolls this machine's SOPS key with `sops-enroll` and shows the private
#    recipient changes to review. It does not publish them.
# 4. Asks before running `switch`, which applies nixos-config-private.
# It never commits or pushes.
let
  jj = "${pkgs.jujutsu}/bin/jj";
in
pkgs.writeShellScriptBin "personal-setup"
  # bash
  ''
    set -euo pipefail

    RED='\033[0;31m'
    GREEN='\033[0;32m'
    NC='\033[0m'
    say() { echo -e "''${GREEN}personal-setup:''${NC} $*"; }
    die() {
      echo -e "''${RED}personal-setup: $*''${NC}" >&2
      exit 1
    }

    [ $# -eq 0 ] || die "usage: personal-setup (no arguments)"
    [ "$(id -u)" -ne 0 ] || die "run it as yourself, not root; switch asks for sudo itself"

    REPOS=(nixos-config nixos-config-private)

    # 1. Access.
    op vault list >/dev/null 2>&1 ||
      die "op isn't signed in. Open 1Password, sign in, turn on Settings > Developer > Use the SSH agent and Integrate with 1Password CLI, then run this again."
    say "checking GitHub over SSH (approve in 1Password if it asks)..."
    if ! ssh -T git@github.com 2>&1 | grep -q "successfully authenticated"; then
      die "GitHub doesn't accept this machine's SSH key: add users/nick/ssh/<Hostname>.pub to GitHub, then run this again"
    fi

    # 2. Checkouts, all in one root: ~/Developer, unless only ~/.config has them.
    ROOT=""
    for root in Developer .config; do
      for repo in "''${REPOS[@]}"; do
        if [ -e "$HOME/$root/$repo" ]; then
          if [ -n "$ROOT" ] && [ "$ROOT" != "$HOME/$root" ]; then
            die "found checkouts in both ~/Developer and ~/.config; keep one pair in one place, then run this again"
          fi
          ROOT=$HOME/$root
        fi
      done
    done
    ROOT=''${ROOT:-$HOME/Developer}
    mkdir -p "$ROOT"
    for repo in "''${REPOS[@]}"; do
      if [ -e "$ROOT/$repo" ]; then
        say "$repo: already in $ROOT, leaving it as it is"
      else
        say "$repo: cloning into $ROOT..."
        ${jj} git clone --colocate "git@github.com:nickkadutskyi/$repo.git" "$ROOT/$repo"
      fi
    done

    # 3. This machine's SOPS key. Enrollment writes the private recipient
    # changes for review; it does not publish them, and a rerun is a no-op
    # once the machine is registered.
    say "enrolling this machine's SOPS key (review the private changes; nothing is published)..."
    (cd "$ROOT/nixos-config-private" && ${pkgs.sops-enroll}/bin/sops-enroll)

    # 4. Apply the private configuration.
    read -r -p "Run switch now to apply nixos-config-private? [y/N] " answer </dev/tty
    if [[ $answer == [yY]* ]]; then
      exec switch
    fi
    say "run switch when you're ready"
  ''
