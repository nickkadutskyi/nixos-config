{ machine, ... }:
# 1Password SSH agent: which vaults' keys it offers, on every personal machine.
# Personal-Machine is shared by all personal machines (its key is also the
# source of their shared age key, see init-age.sh); the last vault is the one
# named after this machine, holding its own SSH key.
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
