{ config, pkgs, ... }:
{
  imports = [
    ./shared.nix
  ];
  networking.computerName = "Nick's MacBook Air 0";

  # Needed for macOS Sequoia
  system.stateVersion = 6;
}
