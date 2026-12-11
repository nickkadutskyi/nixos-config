{
  config,
  pkgs,
  lib,

  system,
  machine,
  user,
  inputs,
  ...
}:
let
  # Hard-links identical files in the store (the first run freed 12 of 37 GiB
  # on mba0). It's minutes of heavy disk work, so it runs only on AC power,
  # when nobody has touched the keyboard or mouse for 15 minutes, and between
  # 01:00 and 06:00, at most once every 7 days. A laptop that sleeps through
  # the night runs it in the daytime instead once it's 10 days overdue, still
  # only on AC and idle. It stops as soon as that no longer holds; the next
  # run skips the files already linked.
  optimiseStore = pkgs.writeShellApplication {
    name = "optimise-store";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.gnugrep
    ];
    text = ''
      stamp=/var/db/optimise-store.last
      last=$(stat -c %Y "$stamp" 2>/dev/null || echo 0)
      age=$(( ($(date +%s) - last) / 86400 ))
      [ "$age" -ge 7 ] || exit 0

      # Prints why it shouldn't run now, or nothing.
      blocker() {
        /usr/bin/pmset -g batt | grep -q "'AC Power'" || { echo "on battery"; return; }
        idle=$(/usr/sbin/ioreg -c IOHIDSystem | awk '/HIDIdleTime/ { print int($NF / 1e9); exit }')
        [ "$idle" -ge 900 ] || { echo "in use"; return; }
        hour=$(date +%-H)
        if { [ "$hour" -lt 1 ] || [ "$hour" -ge 6 ]; } && [ "$age" -lt 10 ]; then
          echo "outside the night window"
        fi
      }

      [ -z "$(blocker)" ] || exit 0
      echo "== $(date) optimising, last run $age days ago"
      /nix/var/nix/profiles/default/bin/nix store optimise &
      pid=$!
      # Keeps the Mac from idle-sleeping (and, on AC, from system sleep) until it finishes.
      /usr/bin/caffeinate -i -s -w "$pid" &
      while kill -0 "$pid" 2>/dev/null; do
        sleep 60
        reason=$(blocker)
        if [ -n "$reason" ]; then
          echo "== $(date) stopping: $reason"
          kill "$pid"
          wait "$pid" || true
          exit 0
        fi
      done
      wait "$pid"
      touch "$stamp"
      echo "== $(date) done"
    '';
  };
in
{
  determinateNix = {
    # Enable Determinate Nix to handle your Nix configuration rather than nix-darwin
    enable = true;
    # Custom settings written to /etc/nix/nix.custom.conf
    customSettings = {
      eval-cores = 0;
      # Project flakes may opt into the devenv cache without daemon trust.
      extra-trusted-substituters = [ "https://devenv.cachix.org" ];
      extra-substituters = [
        "https://nix-community.cachix.org"
        "https://cache.numtide.com"
      ];
      extra-trusted-public-keys = [
        "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    };
  };

  system.activationScripts.postActivation.text = ''
    # Stops fseventsd sending events for the /nix volume. Once Finder has
    # followed a symlink into /nix/store (a `result` link, say), it re-lists the
    # whole store on every event, at 100% CPU, even after the window closes.
    # The marker is undocumented and fseventsd ignores it when no_log is also
    # there; it's read when the volume mounts, so it applies after a reboot.
    # See https://sandydoo.me/writing/2026-12-finder-on-macos-is-slowing-down-your-nix-builds/
    /bin/mkdir -p /nix/.fseventsd
    /bin/rm -f /nix/.fseventsd/no_log
    if [ ! -e /nix/.fseventsd/ignore ]; then
      /usr/bin/touch /nix/.fseventsd/ignore
      echo "Added /nix/.fseventsd/ignore; reboot to stop FSEvents on /nix"
    fi
  '';

  # "Wake for network access" in System Settings (pmset womp).
  networking.wakeOnLan.enable = true;

  # Determinate Nixd garbage collects on its own, but never deletes old system
  # generations, and each one keeps its store paths alive. Drop the ones older
  # than 7 days weekly (keeping the newest 5) and let Determinate collect what
  # they held; Determinate advises against running a second collector. launchd
  # runs a missed interval when the Mac wakes.
  launchd.daemons.prune-system-generations = {
    path = [ "/nix/var/nix/profiles/default/bin" ];
    script = "${pkgs.prune-generations}/bin/prune-generations /nix/var/nix/profiles/system 7 5";
    serviceConfig = {
      StartCalendarInterval = [
        {
          Weekday = 0;
          Hour = 12;
          Minute = 0;
        }
      ];
      ProcessType = "Background";
      StandardOutPath = "/var/log/prune-system-generations.log";
      StandardErrorPath = "/var/log/prune-system-generations.log";
    };
  };

  # Checks every 30 minutes whether optimise-store (above) may run; it exits
  # at once unless it's due and the Mac is idle and on AC.
  launchd.daemons.optimise-store = {
    script = "${optimiseStore}/bin/optimise-store";
    serviceConfig = {
      StartInterval = 1800;
      ProcessType = "Background";
      LowPriorityIO = true;
      Nice = 10;
      StandardOutPath = "/var/log/optimise-store.log";
      StandardErrorPath = "/var/log/optimise-store.log";
    };
  };

  # Remote Login with keys only. A password would let anyone who can reach
  # port 22 (the LAN, café Wi-Fi, the tailnet) guess the admin password that
  # also unlocks sudo. sshd keeps the first value it reads, and this file
  # (sshd_config.d/100-nix-darwin.conf) sorts after Apple's 100-macos.conf,
  # which sets none of these.
  services.openssh = {
    enable = true;
    extraConfig = ''
      PasswordAuthentication no
      KbdInteractiveAuthentication no
      PermitRootLogin no
    '';
  };

  # Pin the system registry to this configuration's locked nixpkgs input.
  environment.etc."nix/registry.json".text = builtins.toJSON {
    version = 2;
    flakes = [
      {
        from = {
          type = "indirect";
          id = "nixpkgs";
        };
        to = {
          type = "path";
          path = inputs.nixpkgs.outPath;
          inherit (inputs.nixpkgs) narHash;
        }
        // lib.optionalAttrs (inputs.nixpkgs ? rev) {
          inherit (inputs.nixpkgs) rev;
        };
        exact = true;
      }
    ];
  };

  environment.systemPackages = [
    inputs.neovim-nightly-overlay.packages.${pkgs.stdenv.hostPlatform.system}.default
    # pkgs.neovim
  ];

  # Enable macOS built-in Apache
  services.httpd-darwin.enable = true;
  # Only this Mac's Caddy talks to Apache, so keep it off the LAN
  services.httpd-darwin.listen = [
    "127.0.0.1:81"
    "127.0.0.1:444"
  ];

  system.primaryUser = "nick";

  users.users.nick = {
    name = "nick";
    home = "/Users/nick";
    shell = pkgs.zsh;
  };

  nix-homebrew = {
    enable = true;
    # nix-homebrew names brew after its own lock, so name our brew-src after
    # ours. The version is only shown by `brew --version` and in receipts.
    package = lib.mkDefault (
      let
        ref = (lib.importJSON ../flake.lock).nodes.brew-src.original.ref or null;
        version = if ref != null then ref else "main-${inputs.brew-src.shortRev}";
      in
      inputs.brew-src
      // {
        name = "brew-${version}";
        inherit version;
      }
    );
    enableRosetta = true;
    # User owning the Homebrew prefix
    user = user;
    # Optional: Declarative tap management
    taps = {
      "homebrew/homebrew-core" = inputs.homebrew-core;
      "homebrew/homebrew-cask" = inputs.homebrew-cask;
      "nickkadutskyi/homebrew-cask" = inputs.nickkadutskyi-homebrew-cask;
      "dunglas/homebrew-frankenphp" = inputs.dunglas-homebrew-frankenphp;
      "shivammathur/homebrew-php" = inputs.shivammathur-homebrew-php;
      "shivammathur/homebrew-extensions" = inputs.shivammathur-homebrew-extensions;
      "ampcode/homebrew-tap" = inputs.ampcode-homebrew-tap;
    };
    # With mutableTaps disabled, taps can no longer be added imperatively with `brew tap`.
    mutableTaps = false;
  };

  homebrew = {
    enable = true;
    masApps = {
      "1Blocker - Ad Blocker" = 1365531024;
      "1Password for Safari" = 1569813296; # 1Password Safari extension only
      "BetterJSON for Safari" = 1511935951;
      "Easy CSV Editor" = 1171346381;
      "iA Writer" = 775737590;
      "Keynote" = 361285480;
      "Magnet" = 441258766; # Window manager with iCloud sync
      "MsgFiler 4" = 6478043112;
      "Numbers" = 361304891;
      "Pages" = 361309726;
      "Redirect Web for Safari" = 1571283503;
      "Reeder" = 6475002485;
      "Snippety - Snippets Manager" = 1530751461;
      "TestFlight" = 899247664;
      # "Xcode" = 497799835;
    };
    casks = [
      "1password" # 1Password 8 main app
      "amp-app"
      "betterzip"
      "bibdesk" # reference manager
      "chatgpt"
      "cleanshot"
      "clickup"
      "claude"
      "claude-code@latest"
      "codex"
      "discord"
      "flashspace"
      "ghostty@tip"
      "google-chrome"
      "gpg-suite"
      "grok-build"
      "hazel"
      "jetbrains-toolbox"
      "karabiner-elements"
      "little-snitch"
      "mullvad-vpn"
      "openusage"
      "pandora"
      "rapidapi"
      "rex-app@snapshot"
      "splashtop-business"
      "tailscale-app"
      "telegram"
      "transmission"
      "transmit"
      "typeface"
      "ungoogled-chromium"
      # Upwork may return 403 error sometimes so run switch again.
      "nickkadutskyi/homebrew-cask/upwork"
      "windows-app"
      "zoom"
    ];
    brews = [
      "ampcode/tap/ampcode"
      {
        name = "caddy";
        restart_service = true;
      }
      "ca-certificates"
      "ncurses"
      "dunglas/frankenphp/frankenphp"
      "opencode"
      "xz"
    ];
    global.autoUpdate = false;
    onActivation = {
      # Remove unlisted packages without zapping app data.
      cleanup = "uninstall";
      # Update Homebrew and taps through the flake lock, not during activation.
      autoUpdate = false;
      upgrade = true;
      extraFlags = [
        "--verbose"
        "--force"
      ];
    };
    # `brew bundle` cleanup resets Homebrew's trust store to what the Brewfile
    # declares, so the taps must be trusted here, not only in nix-homebrew.
    taps = map (name: {
      inherit name;
      trusted = true;
    }) (builtins.attrNames config.nix-homebrew.taps);
  };

  environment.customIcons = {
    enable = true;
    icons = [
      {
        path = "/Applications/Upwork.app";
        icon = ./icons/upwork.icns;
      }
    ];
  };

  # Enable the touch-id authentication for sudo via tmux reattach and in proper file
  environment.etc."pam.d/sudo_local".text = ''
    # Managed by Nix-Darwin
    auth       optional       ${pkgs.pam-reattach}/lib/pam/pam_reattach.so ignore_ssh
    auth       sufficient     pam_tid.so
  '';

  services.dnsmasq = {
    enable = true;
    addresses = {
      test = "127.0.0.1";
    };
  };

  # Overriding dnsmasq to use /bin/wait4path
  launchd.daemons.dnsmasq.serviceConfig.ProgramArguments = lib.mkIf config.services.dnsmasq.enable (
    let
      mapA = f: attrs: with builtins; attrValues (mapAttrs f attrs);
      command =
        "${config.services.dnsmasq.package}/bin/dnsmasq "
        + "--listen-address=${config.services.dnsmasq.bind} "
        + "--port=${toString config.services.dnsmasq.port} "
        + "--keep-in-foreground "
        + pkgs.lib.strings.concatMapStrings (x: " " + x) (
          mapA (domain: addr: "--address=/${domain}/${addr} ") config.services.dnsmasq.addresses
        );
    in
    lib.mkForce [
      "/bin/sh"
      "-c"
      "/bin/wait4path /nix/store && exec ${command}"
    ]
  );
}
