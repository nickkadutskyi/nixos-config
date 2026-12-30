{
  config,
  pkgs,
  user,
  ...
}:

# NixOS in WSL on kb-rog0, a Windows laptop with another admin. Any Windows
# admin can read everything in here, so it gets no secrets: no SOPS key, no
# Xilo token and no login to the tailnet. nixos-config-private only adds Rex
# and lets the Macs build here.
{
  wsl = {
    enable = true;
    defaultUser = user;
    # Don't mount C: or run Windows programs, so nothing here touches Windows
    # by accident. Only modules/nixos/windows mounts C:, for a moment, to copy
    # files there. It's no security boundary: WSL runs as a Windows admin,
    # and root here can mount C: and read every account's files.
    wslConf = {
      interop = {
        enabled = false;
        appendWindowsPath = false;
      };
      automount.enabled = false;
    };
  };

  # WSL's own settings. Windows reads them before it starts WSL, so a change
  # needs a `wsl --shutdown` after the switch.
  windows.homeFiles.".wslconfig" = pkgs.writeText "wslconfig" ''
    # Written by NixOS in kb-rog0-wsl. Change it in nixos-config.
    [general]
    instanceIdleTimeout=-1

    [wsl2]
    networkingMode=mirrored
    memory=32GB
    vmIdleTimeout=-1
  '';

  # WSL's mirrored networking shares the laptop's addresses and ports with
  # Windows, whose own SSH server has port 22. Tailscale runs on Windows only.
  services.openssh.ports = [ 2222 ];

  time.timeZone = "America/Los_Angeles";

  # WSL gets 20 threads and 32 GB of the laptop. The defaults allow 20 jobs x 20
  # threads, which can run out of memory when several large packages compile at
  # once.
  nix.settings = {
    max-jobs = 4;
    cores = 5;
  };
  # For all builds together: kill one at 12 GB, so a large language model fits
  # next to them in the laptop's 48 GB. No MemoryHigh: it slows a build that
  # needs more so much that it hangs instead of failing. Only root's own
  # builds, such as `sudo nixos-rebuild`, bypass the daemon and so this limit.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryMax = "12G";
    MemorySwapMax = "0";
  };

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
