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
  # Hostname from the configuration's name, e.g. Nicks-MacBook-Air-0.
  networking.hostName = lib.mkDefault machine;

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

  programs.zsh = {
    # Home Manager populates fpath and initializes the prompt later, so the
    # global defaults just do the same work twice. Both compinit calls also
    # share $ZDOTDIR/.zcompdump with different fpaths, so each one rebuilt the
    # dump on every interactive shell.
    enableGlobalCompInit = false;
    promptInit = "";
  };

  # Includes each machine's own key, so a session that hops here with this
  # machine's forwarded agent can ssh back in.
  users.users.${user}.openssh.authorizedKeys.keys = import ../lib/personal-keys.nix;

  # sudo resets the environment, dropping SSH_CONNECTION, so in `sudo -s` over
  # SSH the prompt no longer knows it's remote and hides the hostname.
  security.sudo.extraConfig = ''
    Defaults env_keep += "SSH_CONNECTION SSH_CLIENT SSH_TTY"
  '';
}
