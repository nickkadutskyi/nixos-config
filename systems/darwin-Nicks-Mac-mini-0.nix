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
let
  inherit (pkgs) attic-push-devenv list-projects;

  # Runs attic-push-devenv in every project from list-projects (the same list
  # prd shows) that has a devenv flake at its root or in ./nix.
  attic-push-devenv-all = pkgs.writeShellApplication {
    name = "attic-push-devenv-all";
    runtimeInputs = [
      attic-push-devenv
      list-projects
      pkgs.gnugrep
    ];
    text = ''
      list-projects | while IFS= read -r project; do
        grep -qs devenv "$project/flake.nix" "$project/nix/flake.nix" || continue
        (cd "$project" && attic-push-devenv) || echo "failed: $project"
      done
    '';
  };
in
{
  imports = [
    ./darwin.nix
  ];

  # Nicks-Mac-mini specific configuration

  home-manager.users.${user}.launchd.agents = {
    # The mini builds things first, so it fills the Attic cache the MacBook Air
    # pulls from. Rebuilds and pushes devenv shells every 6 hours, which covers
    # shells built before the post-build hook ran and flake.lock changes pulled
    # from elsewhere.
    attic-push-devenv = {
      enable = true;
      config = {
        ProgramArguments = [ "${attic-push-devenv-all}/bin/attic-push-devenv-all" ];
        EnvironmentVariables.PATH = "/nix/var/nix/profiles/default/bin:/usr/bin:/bin";
        StartInterval = 6 * 60 * 60;
        RunAtLoad = true;
        ProcessType = "Background";
        LowPriorityIO = true;
        Nice = 10;
        StandardOutPath = "/Users/${user}/Library/Logs/attic-push-devenv.log";
        StandardErrorPath = "/Users/${user}/Library/Logs/attic-push-devenv.log";
      };
    };

    # Pushes every path in the store at 4 AM, covering what the post-build hook
    # never sees, such as paths downloaded from caches other than
    # cache.nixos.org. launchd runs a missed run when the mini wakes.
    attic-backfill = {
      enable = true;
      config = {
        ProgramArguments = [ "${pkgs.attic-backfill}/bin/attic-backfill" ];
        EnvironmentVariables.PATH = "/nix/var/nix/profiles/default/bin:/usr/bin:/bin";
        StartCalendarInterval = [
          {
            Hour = 4;
            Minute = 0;
          }
        ];
        ProcessType = "Background";
        LowPriorityIO = true;
        Nice = 10;
        StandardOutPath = "/Users/${user}/Library/Logs/attic-backfill.log";
        StandardErrorPath = "/Users/${user}/Library/Logs/attic-backfill.log";
      };
    };
  };

  nix = {
    linux-builder = {
      enable = false;
      ephemeral = true;
      maxJobs = 4;
      config = {
        virtualisation = {
          darwin-builder = {
            diskSize = 30 * 1024;
            memorySize = 8 * 1024;
          };
          cores = 6;
        };
      };
    };
    settings = {
      extra-trusted-users = [
        "@admin"
        user
      ];
    };
  };

  # File sharing without guest access (only logins, over the LAN or Tailscale),
  # and Internet Sharing off: it only ever shared Ethernet to a USB adapter for
  # setting up x2400, and when that adapter is plugged in it hands out DHCP
  # and DNS on it and NATs to the LAN. nix-darwin has no options for either,
  # so set them here and only when they drift.
  system.activationScripts.postActivation.text = ''
    if [ "$(/usr/bin/defaults read /Library/Preferences/SystemConfiguration/com.apple.smb.server AllowGuestAccess 2>/dev/null)" != 0 ]; then
      echo "Disabling SMB guest access..."
      /usr/sbin/sysadminctl -smbGuestAccess off
    fi
    nat=/Library/Preferences/SystemConfiguration/com.apple.nat.plist
    if [ "$(/usr/libexec/PlistBuddy -c 'Print :NAT:Enabled' "$nat" 2>/dev/null)" = 1 ]; then
      echo "Turning off Internet Sharing..."
      /usr/libexec/PlistBuddy -c 'Set :NAT:Enabled 0' "$nat"
      /bin/launchctl bootout system/com.apple.NetworkSharing 2>/dev/null || true
    fi
  '';

  users.users.${user} = {
    openssh.authorizedKeys.keys = [
      # Own key, so a session that hops here with this machine's forwarded
      # agent can ssh back in.
      (builtins.readFile ../users/${user}/ssh/Nicks-Mac-mini-0.pub)
      (builtins.readFile ../users/${user}/ssh/Nicks-MacBook-Air-0.pub)
      (builtins.readFile ../users/${user}/ssh/Nicks-MacBook-Air-1.pub)
      (builtins.readFile ../users/${user}/ssh/Nicks-iPhone-0.pub)
    ];
  };

  homebrew = {
    casks = [
      "adobe-creative-cloud"
      "dropbox"
      # Manages reading materials and e-books
      # "crossover" # keeping specific version instead of latest
      # Required by VeraCrypt on Apple Silicon to mount encrypted volumes
      # "fuse-t" # FIXME: this has an error in definition
      "hhkb"
      "steam"
      # "veracrypt-fuse-t"
      "vmware-fusion"
    ];
  };

  environment.customIcons = {
    enable = true;
    icons = [
      {
        path = "/Users/${user}/Tizen/tizen-studio/TizenStudio.app";
        icon = ../modules/home-manager/tools/tizen/icons/tizen.icns;
      }
      {
        path = "/Users/${user}/Tizen/tizen-studio/tools/certificate-manager/Certificate-manager.app";
        icon = ../modules/home-manager/tools/tizen/icons/certificate_manager.icns;
      }
      {
        path = "/Users/${user}/Tizen/tizen-studio/tools/device-manager/bin/device-manager.app";
        icon = ../modules/home-manager/tools/tizen/icons/device_manager.icns;
      }
    ];
  };
}
