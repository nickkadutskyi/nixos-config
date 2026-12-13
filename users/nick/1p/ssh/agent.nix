{ machine, ... }:
# 1Password SSH agent: which vaults' keys it offers, on every personal machine.
# Personal-Machine is shared by all personal machines. The last vault is the
# one named after this machine, holding its own SSH key. SOPS no longer uses
# either key: each machine decrypts with its own key in /var/lib/sops-nix.
# toml
''
  [[ssh-keys]]
  vault = "Private"
  [[ssh-keys]]
  vault = "Clients"
  [[ssh-keys]]
  vault = "EPDS"
  [[ssh-keys]]
  vault = "Personal-Machine"
  [[ssh-keys]]
  vault = "${machine}"
''
