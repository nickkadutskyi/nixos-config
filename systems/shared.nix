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
let
  devenvCache = "https://devenv.cachix.org";
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;
in
{
  # Hostname from the configuration's name, e.g. Nicks-MacBook-Air-0.
  networking.hostName = lib.mkDefault machine;

  nix = {
    package = inputs.nix-src.packages.${system}.default;
    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      lazy-trees = true;
      eval-cores = 0;
      flake-registry = "https://channels.nixos.org/flake-registry.json";
      extra-substituters = [
        "https://install.determinate.systems/"
        "https://nix-community.cachix.org"
        "https://cache.numtide.com"
        "https://xilos.dev/c/stubbedev/main"
      ]
      ++ lib.optional isLinux devenvCache;
      # On macOS, projects may opt in without enabling this cache globally.
      extra-trusted-substituters = lib.optional isDarwin devenvCache;
      extra-trusted-public-keys = [
        "cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM="
        "cache.flakehub.com-4:Asi8qIv291s0aYLyH6IOnr5Kf6+OF14WVjkE6t3xMio="
        "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "xilos.dev/stubbedev/main-1:397R6S49v/FSvP+mZ3HlKrVN1KXhgzHIEIHxA/UuG6Y="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    };
  };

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

  environment.shellAliases = {
    mon = lib.mkDefault "btop";
  };
}
