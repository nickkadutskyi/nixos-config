{ machine, ... }:
# 1Password SSH agent: which vaults' keys it offers, on every personal machine.
# The last vault is named after this machine and holds its own SSH login key.
# SOPS does not use SSH keys: each machine decrypts with /var/lib/sops-nix/key.txt.
# toml
''
  [[ssh-keys]]
  vault = "Private"
  [[ssh-keys]]
  vault = "Clients"
  [[ssh-keys]]
  vault = "EPDS"
  [[ssh-keys]]
  vault = "${machine}"
''
