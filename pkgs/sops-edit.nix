{ pkgs }:
# SOPS with only the admin age key from 1Password, run as `sops-edit` from the
# root of nixos-config-private: `sops-edit secrets/personal/secrets.yaml`
# edits, `sops-edit updatekeys -y <file>` applies recipient changes.
#
# It first checks that 1Password answers, so a closed or locked app gives a
# clear error. SOPS itself ignores a failing key command and tries every other
# identity it finds. So SOPS runs with an empty, temporary HOME and
# XDG_CONFIG_HOME and no age key variables: it can't read
# ~/.config/sops/age/keys.txt, ~/.ssh/id_ed25519 or another identity, and a
# file decrypts only with the admin key or not at all.
#
# SOPS runs SOPS_AGE_KEY_CMD itself, so the key never sits in an environment
# variable the editor inherits (SOPS_AGE_KEY would) or in a file. 1Password may
# reuse an unlocked CLI session instead of asking every time.
#
# The editor is Neovim without your config or plugins, swap, write backups,
# undo files or shada, so no plugin sees the plaintext and no copy stays on
# disk. Save and quit (:wq) to encrypt; quit without saving to change nothing.
let
  # On NixOS the 1Password app only talks to its setgid wrapper, not to op in
  # the store.
  op = if pkgs.stdenv.hostPlatform.isDarwin then "${pkgs._1password-cli}/bin/op" else "/run/wrappers/bin/op";
  # Reads the admin key with the caller's real HOME and XDG_CONFIG_HOME, which
  # op needs to find its config.
  readAdminKey = pkgs.writeShellScript "sops-edit-read-admin-key" ''
    export HOME=$SOPS_EDIT_HOME
    if [ -n "''${SOPS_EDIT_XDG_CONFIG_HOME:-}" ]; then
      export XDG_CONFIG_HOME=$SOPS_EDIT_XDG_CONFIG_HOME
    else
      unset XDG_CONFIG_HOME
    fi
    exec ${op} read --no-newline op://Admin/sops-admin/password
  '';
in
pkgs.writeShellScriptBin "sops-edit"
  # bash
  ''
    set -uo pipefail

    if ! ${op} vault get Admin >/dev/null; then
      echo "sops-edit: can't read the Admin vault from 1Password. Open and unlock 1Password, turn on Settings > Developer > Integrate with 1Password CLI, then try again." >&2
      exit 1
    fi

    export SOPS_EDIT_HOME=$HOME
    export SOPS_EDIT_XDG_CONFIG_HOME=''${XDG_CONFIG_HOME:-}
    EMPTY_HOME=$(mktemp -d)
    trap 'rm -rf "$EMPTY_HOME"' EXIT
    export HOME=$EMPTY_HOME XDG_CONFIG_HOME=$EMPTY_HOME
    unset SOPS_AGE_KEY SOPS_AGE_KEY_FILE SOPS_AGE_SSH_PRIVATE_KEY_FILE SOPS_AGE_SSH_PRIVATE_KEY_CMD
    export SOPS_AGE_KEY_CMD=${readAdminKey}
    export SOPS_EDITOR="${pkgs.neovim-nightly}/bin/nvim --clean -n --cmd 'set nobackup nowritebackup noundofile'"
    ${pkgs.sops}/bin/sops "$@"
  ''
