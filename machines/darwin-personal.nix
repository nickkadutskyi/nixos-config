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
  imports = [ ./personal.nix ];

  # Needed for macOS Sequoia
  system.stateVersion = 6;

  environment.shells = [
    pkgs.bashInteractive
    pkgs.zsh
  ];
  # Packages for all users on the system
  environment.systemPackages = [
    pkgs.dnsmasq # wildcard *.test for local development
  ];
  # Set Git commit hash for darwin-version.
  system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;

  networking.dns = [
    "1.1.1.1"
    "9.9.9.9"
    "8.8.8.8"
  ];
  networking.knownNetworkServices = [
    "Ethernet"
    "Wi-Fi"
  ];
}
