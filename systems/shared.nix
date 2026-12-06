{
  config,
  pkgs,
  lib,

  system,
  machine,
  user,
  inputs,
  ...
}:
{
  environment.systemPackages = [
    pkgs.btop
    # Faster alternative to find
    pkgs.fd
    # GNU find, xargs, locate, updatedb utilities
    pkgs.findutils
    pkgs.git
    # GNU Tools for consistency across systems
    pkgs.gnutar
    pkgs.gnused
    pkgs.gnugrep
    # Faster alternative to grep
    pkgs.ripgrep
    # Multiplexing
    pkgs.tmux
    # Shows directory structure
    pkgs.tree
    pkgs.wget
  ];

  # sudo resets the environment, dropping SSH_CONNECTION, so in `sudo -s` over
  # SSH the prompt no longer knows it's remote and hides the hostname.
  security.sudo.extraConfig = ''
    Defaults env_keep += "SSH_CONNECTION SSH_CLIENT SSH_TTY"
  '';
}
