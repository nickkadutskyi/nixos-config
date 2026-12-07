{ config, pkgs, ... }:
{
  imports = [
    ./shared.nix
  ];
  networking.computerName = "Nick's Mac mini 0";
}
