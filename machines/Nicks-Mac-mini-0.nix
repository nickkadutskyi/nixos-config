{ config, pkgs, ... }:
{
  networking.computerName = "Nick's Mac mini 0";

  # Needed for macOS Sequoia
  system.stateVersion = 6;
}
