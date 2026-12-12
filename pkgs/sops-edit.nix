{ pkgs }:
# SOPS with the admin age key from 1Password, run as `sops-edit` from the root
# of nixos-config-private: `sops-edit secrets/personal/secrets.yaml` edits,
# `sops-edit updatekeys -y <file>` applies recipient changes. Any other age
# identities sops finds (e.g. ~/.config/sops/age/keys.txt) still work too.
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
in
pkgs.writeShellScriptBin "sops-edit"
  # bash
  ''
    export SOPS_AGE_KEY_CMD="${op} read --no-newline op://Admin/sops-admin/password"
    export SOPS_EDITOR="${pkgs.neovim-nightly}/bin/nvim --clean -n --cmd 'set nobackup nowritebackup noundofile'"
    unset SOPS_AGE_KEY
    exec ${pkgs.sops}/bin/sops "$@"
  ''
