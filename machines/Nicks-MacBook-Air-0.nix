{ config, pkgs, ... }:
{
  imports = [
    ./shared.nix
  ];
  networking.computerName = "Nick's MacBook Air 0";
}
