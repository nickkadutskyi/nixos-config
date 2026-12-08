# Public keys of the personal devices. Each key here can log in as nick on
# every machine (systems/shared.nix) and also gets a root shell in the initrd
# SSH unlock of mba1 and x2400, before the disk is decrypted.
#
# Never add users/nick/ssh/Server-ThinkPad-x240-0.pub: x2400 must hold no key
# the personal machines accept. The Makefile's install-time root list is
# separate.
map (m: builtins.readFile ../users/nick/ssh/${m}.pub) [
  "Nicks-MacBook-Air-0"
  "Nicks-MacBook-Air-1"
  "Nicks-Mac-mini-0"
  "Nicks-iPhone-0"
]
