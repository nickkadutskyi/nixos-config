{
  config,
  pkgs,
  lib,

  inputs,
  machine,
  system,
  isWSL,
  user,
  ...
}:
{
  imports = [
    ./darwin.nix
  ];

  users.users.${user} = {
    openssh.authorizedKeys.keys = [
      # Own key, so a session that hops here with this machine's forwarded
      # agent can ssh back in.
      (builtins.readFile ../users/${user}/ssh/Nicks-MacBook-Air-0.pub)
      (builtins.readFile ../users/${user}/ssh/Nicks-MacBook-Air-1.pub)
      (builtins.readFile ../users/${user}/ssh/Nicks-Mac-mini-0.pub)
      (builtins.readFile ../users/${user}/ssh/Nicks-iPhone-0.pub)
    ];
  };

  homebrew = {
    casks = [
      # Required by VeraCrypt on Apple Silicon to mount encrypted volumes
      # "fuse-t" # FIXME: error in definition
      # "veracrypt-fuse-t"
    ];
  };
}
