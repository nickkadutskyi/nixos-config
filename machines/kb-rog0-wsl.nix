{
  config,
  pkgs,
  user,
  ...
}:

# NixOS in WSL on kb-rog0, a Windows laptop with another admin. Any Windows
# admin can read everything in here, so it gets no secrets: no SOPS key, no
# Xilo token and no login to the tailnet. nixos-config-private only adds Rex.
{
  wsl = {
    enable = true;
    defaultUser = user;
    # Don't mount C: or run Windows programs, so nothing here touches Windows
    # by accident. It's no security boundary: WSL runs as a Windows admin, and
    # root here can still mount C: by hand and read every account's files.
    wslConf = {
      interop = {
        enabled = false;
        appendWindowsPath = false;
      };
      automount.enabled = false;
    };
  };

  # WSL's mirrored networking shares the laptop's addresses and ports with
  # Windows, whose own SSH server has port 22. Tailscale runs on Windows only.
  services.openssh.ports = [ 2222 ];

  time.timeZone = "America/Los_Angeles";

  # Weekly, as in systems/nixos-personal.nix. The disk image on C: grows with
  # the store and doesn't shrink by itself.
  nix.gc = {
    automatic = true;
    dates = "weekly";
  };
  systemd.services.nix-gc = {
    path = [ config.nix.package ];
    preStart = "${pkgs.prune-generations}/bin/prune-generations /nix/var/nix/profiles/system 7 5";
  };

  # The NixOS release this machine was installed with. It sets the defaults
  # for stateful data (database versions, file locations), so change it only
  # after migrating that data.
  system.stateVersion = "26.11";
}
