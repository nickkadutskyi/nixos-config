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
  nix = {
    package = pkgs.nixVersions.latest;
    extraOptions = ''
      experimental-features = nix-command flakes
      keep-outputs = true
      keep-derivations = true
    '';

    # public binary cache that I use for all my derivations. You can keep
    # this, use your own, or toss it. Its typically safe to use a binary cache
    # since the data inside is checksummed.
    settings = {
      trusted-public-keys = [
        "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
        "nick-main:KJl06cjrR1bMsPGdP58LxjQNe+CHHibEt5ik/qxF3m0="
      ];
      substituters = [
        "https://devenv.cachix.org"
        # Private Attic cache on x2400; netrc-file below holds its token.
        "https://cache.kdtsk.com/nick-main"
      ];
      # The secret is declared in systems/personal.nix.
      netrc-file = config.sops.secrets."attic/netrc".path;
    };
  };
  # Joins the tailnet, which is how this machine reaches the Attic cache on
  # x2400 at home and away. After the first switch run once:
  #   sudo tailscale up
  services.tailscale = {
    enable = true;
    openFirewall = true; # UDP port for direct (non-relayed) connections
  };

  # Manage fonts. We pull these from a secret directory since most of these
  # fonts require a purchase.
  fonts = {
    fontDir.enable = true;

    packages = [
      pkgs.jetbrains-mono
    ];
  };

  # NOTE: if changing this reset cache in GNOME:
  # `gsettings reset org.gnome.desktop.input-sources xkb-options`
  # `gsettings reset org.gnome.desktop.input-sources sources`
  services.xserver.xkb.options = "ctrl:nocaps";
  console.useXkbConfig = true;

  environment.systemPackages = [
    pkgs._1password-gui
    pkgs._1password-cli
    pkgs.google-chrome
    pkgs.ghostty
    pkgs.git
    pkgs.jujutsu
    pkgs.xclip
    pkgs.tree-sitter
    pkgs.clang
  ];

  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    # Certain features, including CLI integration and system authentication support,
    # require enabling PolKit integration on some desktop environments (e.g. Plasma).
    polkitPolicyOwners = [ "nick" ];
  };

  # Weekly, drop system generations older than 7 days (keeping the newest 5),
  # then collect garbage and hard-link identical files in the store. Timers
  # are persistent, so a run missed while asleep happens at the next boot.
  nix.gc = {
    automatic = true;
    dates = "weekly";
  };
  systemd.services.nix-gc = {
    path = [ config.nix.package ];
    preStart = "${pkgs.prune-generations}/bin/prune-generations /nix/var/nix/profiles/system 7 5";
  };
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };

  nix.settings = {
    extra-experimental-features = [
      "nix-command"
      "flakes"
    ];
  };

  # networking.hostName = "nixos"; # Define your hostname.
  # networking.wireless.enable = true;  # Enables wireless support via wpa_supplicant.

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Enable networking
  networking.networkmanager.enable = true;
  # Publish this machine on the LAN as <hostname>.local, like the
  # Macs, and resolve other machines' .local names. GNOME already runs Avahi.
  services.avahi = {
    nssmdns4 = true;
    settings.publish = {
      disable-publishing = false;
      publish-addresses = true;
    };
  };

  # Set your time zone.
  time.timeZone = "America/Los_Angeles";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";

  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_US.UTF-8";
    LC_IDENTIFICATION = "en_US.UTF-8";
    LC_MEASUREMENT = "en_US.UTF-8";
    LC_MONETARY = "en_US.UTF-8";
    LC_NAME = "en_US.UTF-8";
    LC_NUMERIC = "en_US.UTF-8";
    LC_PAPER = "en_US.UTF-8";
    LC_TELEPHONE = "en_US.UTF-8";
    LC_TIME = "en_US.UTF-8";
  };

  # Enable the X11 windowing system.
  services.xserver.enable = true;

  # Enable the GNOME Desktop Environment.
  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # Configure keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "colemak";
  };

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # Enable sound with pipewire.
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    pulse.enable = true;
    # If you want to use JACK applications, uncomment this
    #jack.enable = true;

    # use the example session manager (no others are packaged yet so this is enabled by default,
    # no need to redefine it in your config for now)
    #media-session.enable = true;
  };

  # Enable touchpad support (enabled default in most desktopManager).
  # services.xserver.libinput.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.users."nick" = {
    isNormalUser = true;
    description = "Nick Kadutskyi";
    # wheel comes from systems/nixos.nix.
    extraGroups = [ "networkmanager" ];
    packages = with pkgs; [
      #  thunderbird
    ];
  };

  # Install firefox.
  programs.firefox.enable = true;

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # Some programs need SUID wrappers, can be configured further or are
  # started in user sessions.
  # programs.mtr.enable = true;
  # programs.gnupg.agent = {
  #   enable = true;
  #   enableSSHSupport = true;
  # };

  # Open ports in the firewall.
  # networking.firewall.allowedTCPPorts = [ ... ];
  # networking.firewall.allowedUDPPorts = [ ... ];
  # Or disable the firewall altogether.
  # networking.firewall.enable = false;
}
