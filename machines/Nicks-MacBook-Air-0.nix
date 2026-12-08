{ config, pkgs, ... }:
{
  networking.computerName = "Nick's MacBook Air 0";

  # Needed for macOS Sequoia
  system.stateVersion = 6;
}
