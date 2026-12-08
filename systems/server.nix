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
  # Be careful updating this.
  boot.kernelPackages = pkgs.linuxPackages_latest;

  nix = {
    package = pkgs.nixVersions.latest;
    # Weekly, hard-link identical files in the store so each is stored once.
    optimise = {
      automatic = true;
      dates = [ "weekly" ];
    };

    settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      # No keep-outputs/keep-derivations: builds happen on mba1, so garbage
      # collection may drop build-time dependencies here.
      trusted-public-keys = [
        "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
      ];
      substituters = [
        "https://devenv.cachix.org"
      ];
    };
  };

  sops = {
    defaultSopsFile = ../secrets/server/secrets.yaml;
    # Decrypt with the SSH host key (root-only, backed up by restic) instead
    # of an age key file in the home directory. To edit, use a machine with
    # the 1Password key, or here:
    #   sudo SOPS_AGE_KEY="$(sudo ssh-to-age -private-key -i /etc/ssh/ssh_host_ed25519_key)" sops ...
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
    secrets = {
      "nick/hashed_password" = {
        owner = user;
        neededForUsers = true;
      };
    };
  };

  networking.hostName = machine;
  time.timeZone = "America/Los_Angeles";
  i18n.defaultLocale = "en_US.UTF-8";

  # Don't require password for sudo
  security.sudo.wheelNeedsPassword = false;

  # Users and passwords come only from this config; nick's password from sops.
  users.mutableUsers = false;
  users.users.${user}.hashedPasswordFile = config.sops.secrets."nick/hashed_password".path;

  fonts.fontconfig.enable = false;

  environment.systemPackages = [ pkgs.gnumake ];
}
