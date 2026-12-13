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

  # Weekly, hard-link identical files in the store so each is stored once.
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };

  networking.hostName = machine;
  time.timeZone = "America/Los_Angeles";
  i18n.defaultLocale = "en_US.UTF-8";

  # Don't require password for sudo
  security.sudo.wheelNeedsPassword = false;

  fonts.fontconfig.enable = false;

  environment.systemPackages = [ pkgs.gnumake ];
}
