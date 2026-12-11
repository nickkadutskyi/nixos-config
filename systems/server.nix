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

  networking.hostName = machine;
  time.timeZone = "America/Los_Angeles";
  i18n.defaultLocale = "en_US.UTF-8";

  # Don't require password for sudo
  security.sudo.wheelNeedsPassword = false;

  fonts.fontconfig.enable = false;

  environment.systemPackages = [ pkgs.gnumake ];
}
