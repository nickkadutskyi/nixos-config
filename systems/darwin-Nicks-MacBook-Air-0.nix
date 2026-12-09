{
  config,
  pkgs,
  lib,

  inputs,
  machine,
  system,
  isWSL,
  user,
  ...
}:
{
  # "Prevent automatic sleeping on power adapter when the display is off", so
  # Rex and SSH can reach it while plugged in. nix-darwin's
  # power.sleep.computer sets battery too. It still sleeps when the lid closes.
  system.activationScripts.postActivation.text = ''
    /usr/bin/pmset -c sleep 0
  '';

  homebrew = {
    casks = [
      # Required by VeraCrypt on Apple Silicon to mount encrypted volumes
      # "fuse-t" # FIXME: error in definition
      # "veracrypt-fuse-t"
    ];
  };
}
