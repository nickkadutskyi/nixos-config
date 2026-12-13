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

  # Keeps it awake with the lid closed while it's on the charger, so Rex and
  # SSH over Tailscale reach it: a sleeping Mac wakes only for some TCP
  # packets, never for Tailscale's UDP. caffeinate -s holds a
  # PreventSystemSleep assertion, which macOS honors only on AC power, so on
  # battery it sleeps as usual with nothing to switch. If caffeinate exits,
  # the assertion goes with it.
  launchd.daemons.caffeinate-on-ac = {
    serviceConfig = {
      ProgramArguments = [
        "/usr/bin/caffeinate"
        "-s"
      ];
      RunAtLoad = true;
      KeepAlive = true;
      ProcessType = "Background";
    };
  };

  homebrew = {
    casks = [
      "tailscale-app"
      # Required by VeraCrypt on Apple Silicon to mount encrypted volumes
      # "fuse-t" # FIXME: error in definition
      # "veracrypt-fuse-t"
    ];
  };
}
