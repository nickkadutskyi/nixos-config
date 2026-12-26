{
  config,
  pkgs,
  lib,
  ...
}:

{
  imports = [
    ./hardware/Nicks-MacBook-Air-1.nix
  ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # The ESP is 1 GB and each kernel+initrd pair takes about 60 MB, so keep a
  # few boot entries instead of one per generation.
  boot.loader.systemd-boot.configurationLimit = 5;

  boot.initrd.luks.devices."luks-3f43ec5d-e1b1-4e37-b8a5-3eef888b9d29" = {
    device = "/dev/disk/by-uuid/3f43ec5d-e1b1-4e37-b8a5-3eef888b9d29";
    # Let swap discard freed pages on the SSD too.
    allowDiscards = true;
  };
  # Root and swap share a passphrase. Ask for swap only after root is unlocked,
  # so systemd-cryptsetup tries the passphrase it cached in the kernel keyring
  # instead of prompting for both at once.
  boot.initrd.systemd.services."systemd-cryptsetup@luks\\x2d3f43ec5d\\x2de1b1\\x2d4e37\\x2db8a5\\x2d3eef888b9d29" = {
    overrideStrategy = "asDropin";
    after = [ "systemd-cryptsetup@luks\\x2d55080c20\\x2d1b50\\x2d4a47\\x2da99c\\x2d78db67482bc7.service" ];
  };

  # SSH into the initrd to unlock the disks remotely, like x2400:
  #   ssh mba1_initrd_lan_eth
  # Only over the Thunderbolt Ethernet adapter (tg3); the Wi-Fi card needs the
  # proprietary wl driver. Port 2221 keeps the initrd host key apart from the
  # system's in known_hosts. Create the host key once before switching:
  #   sudo mkdir -p /etc/secrets/initrd
  #   sudo ssh-keygen -t ed25519 -N "" -f /etc/secrets/initrd/ssh_host_ed25519_key
  boot.initrd = {
    availableKernelModules = [
      "thunderbolt"
      "tg3"
    ];
    network = {
      enable = true;
      # Drop the initrd's DHCP address at switch-root, so ens9 doesn't keep it
      # next to NetworkManager's lease after boot.
      flushBeforeStage2 = true;
      ssh = {
        enable = true;
        port = 2221;
        authorizedKeys = import ../lib/personal-keys.nix;
        hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
      };
    };
    # NetworkManager doesn't run in the initrd, so get an address over Ethernet.
    systemd.network.networks."10-ethernet" = {
      matchConfig.Type = "ether";
      networkConfig.DHCP = "yes";
      # networkd identifies itself by a generated ID, for which the router
      # doesn't hand out the address reserved for this adapter's MAC. The
      # mba1_initrd SSH hosts expect that address.
      dhcpV4Config.ClientIdentifier = "mac";
    };
    # Answer pending disk-unlock prompts on SSH login, then leave a shell for
    # rescue. Uses /etc/profile because root's home in the systemd initrd is
    # /var/empty, so /root/.profile is never read.
    systemd.contents."/etc/profile".text = ''
      if [ -n "$SSH_CONNECTION" ]; then
        systemd-tty-ask-password-agent
      fi
    '';
  };
  # The initrd's networkd leaves its state file behind. If Ethernet wasn't up
  # in the initrd, the file says the network is off, and as NetworkManager
  # never updates it, timesyncd would wait forever instead of syncing. Without
  # the file it assumes the network is up and keeps trying. "+" runs as root.
  systemd.services.systemd-timesyncd.serviceConfig.ExecStartPre =
    "+${pkgs.coreutils}/bin/rm -f /run/systemd/netif/state";
  # Sleep like macOS: on the charger, stay awake with the lid closed or when
  # idle, so SSH and Rex keep working; on battery, suspend on lid close and
  # after idle. logind rechecks a closed lid when the charger is unplugged.
  services.logind.settings.Login = {
    HandleLidSwitch = "suspend";
    HandleLidSwitchExternalPower = "ignore";
  };
  # Unplugging with the lid closed would suspend right away (logind's lid
  # action, or GNOME's idle suspend once idle past 2 minutes). Stay awake for
  # 30 seconds after unplugging instead, so an SSH session survives unplugging
  # and opening the lid. This holds a sleep and lid-switch block inhibitor
  # while the lid is closed on the charger, and for 30 seconds after the last
  # time it was, so it's already held at the moment of unplugging. Opening the
  # lid releases it; when it expires, logind suspends for the closed lid.
  # While it's held, suspend from SSH with `systemctl suspend -i`.
  #
  # It rechecks the lid and charger whenever acpid reports an event, at the
  # end of the 30 seconds, and every minute in case an event was missed
  # (such as across suspend). A missed unplug only makes the grace longer,
  # because the grace starts when the script sees the charger is gone.
  systemd.services.lid-closed-unplug-grace = {
    description = "Stay awake 30 seconds after unplugging with the lid closed";
    wantedBy = [ "multi-user.target" ];
    requires = [ "acpid.service" ];
    after = [
      "systemd-logind.service"
      "acpid.service"
    ];
    # acpi_listen ends when acpid stops, so restart along with it.
    partOf = [ "acpid.service" ];
    path = [
      config.systemd.package
      pkgs.acpid
      pkgs.procps
    ];
    script = ''
      # acpid opens its socket a moment after it starts, such as when both
      # restart in a switch.
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        acpi_listen -t 1 > /dev/null 2>&1 && break
        sleep 0.5
      done
      exec {events}< <(acpi_listen)
      awake_until=0
      on_ac=0
      hold=
      held_at=0
      while true; do
        now=$EPOCHSECONDS
        read -r _ lid < /proc/acpi/button/lid/LID0/state
        read -r ac < /sys/class/power_supply/ADP1/online
        if [ "$lid" = open ]; then
          awake_until=0
        elif [ "$ac" = 1 ] || [ "$on_ac" = 1 ]; then
          # On the charger, or just unplugged: 30 seconds from now.
          awake_until=$((now + 30))
        fi
        on_ac=$ac
        # systemd-inhibit exits if logind refuses the lock, such as while
        # still resuming from suspend; retry on the next pass.
        if [ -n "$hold" ] && ! kill -0 "$hold" 2>/dev/null; then
          echo "Suspend hold ended; retrying"
          hold=
        fi
        timeout=60
        if [ "$now" -lt "$awake_until" ] && [ -z "$hold" ]; then
          echo "Lid closed on the charger: holding off suspend"
          systemd-inhibit --what=sleep:handle-lid-switch --mode=block \
            --who="Lid closed on charger" \
            --why="Keep SSH up for 30 seconds after unplugging" \
            sleep infinity &
          hold=$!
          held_at=$now
        elif [ "$now" -ge "$awake_until" ] && [ -n "$hold" ]; then
          echo "Releasing suspend hold"
          # systemd-inhibit exits 1 once its sleep is killed; don't let
          # that (or a hold that already ended) stop the script under set -e.
          pkill -P "$hold" sleep || true
          wait "$hold" || true
          hold=
        elif [ -n "$hold" ] && [ "$ac" = 0 ]; then
          # Unplugged: wake up when the 30 seconds run out.
          timeout=$((awake_until - now))
        fi
        # logind refuses the lock until a resume has finished, and other
        # ACPI events arrive meanwhile, so recheck a new hold every 2
        # seconds for 10 seconds.
        if [ -n "$hold" ] && [ "$now" -lt $((held_at + 10)) ] && [ "$timeout" -gt 2 ]; then
          timeout=2
        fi
        if read -r -t "$timeout" -u "$events" _; then
          : # An ACPI event (lid, charger, keys): recheck now.
        elif [ $? -le 128 ]; then
          echo "acpi_listen ended"
          exit 1
        fi
      done
    '';
    serviceConfig = {
      Restart = "on-failure";
      RestartSec = "2s";
    };
  };
  # Wake from suspend when the charger is plugged in (ADP1 in
  # /proc/acpi/wakeup, disabled by default), so a closed Air that slept on
  # battery comes back for SSH and Rex once it's charging.
  services.udev.extraRules = ''
    ACTION=="add", SUBSYSTEM=="platform", KERNEL=="ACPI0003:00", ATTR{power/wakeup}="enabled"
  '';
  # acpi_listen for lid-closed-unplug-grace.
  services.acpid.enable = true;
  # Two cores (four threads) and 8 GB of RAM. The defaults allow 4 jobs x 4
  # threads, which can run out of memory when several large packages compile at
  # once. 3 x 3 overlaps a little on purpose: a large package building alone
  # gets most of the CPU, and small ones still build three at a time.
  nix.settings = {
    max-jobs = 3;
    cores = 3;
  };
  # GNOME keeps the only display on with the lid closed, so on the charger the
  # backlight (and the Apple logo, which it lights) stays on. Turn the display
  # off when the lid closes and on when it opens, like macOS. GNOME also turns
  # it back on by itself, such as when the charger is plugged in or out and
  # on resume, so turn it off again whenever that happens with the lid
  # closed. Mutter reports display power changes and UPower the lid.
  systemd.user.services.lid-closed-screen-off = {
    description = "Keep the display off while the lid is closed";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    unitConfig.ConditionUser = "nick";
    path = [
      config.systemd.package
      pkgs.glib
    ];
    script = ''
      mutter=(org.gnome.Mutter.DisplayConfig /org/gnome/Mutter/DisplayConfig
        org.gnome.Mutter.DisplayConfig PowerSaveMode)
      was_closed=
      check() {
        if [ "$(busctl get-property org.freedesktop.UPower \
          /org/freedesktop/UPower org.freedesktop.UPower LidIsClosed)" = "b true" ]; then
          # 3 = off
          if [ "$(busctl --user get-property "''${mutter[@]}")" != "i 3" ]; then
            busctl --user set-property "''${mutter[@]}" i 3
          fi
          was_closed=1
        elif [ -n "$was_closed" ]; then
          busctl --user set-property "''${mutter[@]}" i 0
          was_closed=
        fi
      }
      check
      {
        gdbus monitor --system --dest org.freedesktop.UPower \
          --object-path /org/freedesktop/UPower &
        gdbus monitor --session --dest org.gnome.Mutter.DisplayConfig \
          --object-path /org/gnome/Mutter/DisplayConfig
      } | while read -r _; do check; done
    '';
    # Such as when GNOME Shell restarts.
    serviceConfig = {
      Restart = "always";
      RestartSec = "2s";
    };
  };
  # Turn the screen off after 2 minutes idle on battery and 10 on the charger,
  # like macOS on mba0. GNOME has one delay for both, so this sets it whenever
  # UPower reports a power change. GNOME locks as soon as the screen blanks.
  systemd.user.services.idle-delay-by-power = {
    description = "Screen-off delay by power source";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    after = [ "graphical-session.target" ];
    # Not in the GDM greeter's session, which also reaches graphical-session.target.
    unitConfig.ConditionUser = "nick";
    path = [
      pkgs.glib
      pkgs.dconf
    ];
    script = ''
      key=/org/gnome/desktop/session/idle-delay
      set_delay() {
        if [ "$(cat /sys/class/power_supply/ADP1/online)" = 1 ]; then
          delay="uint32 600"
        else
          delay="uint32 120"
        fi
        if [ "$(dconf read $key)" != "$delay" ]; then
          dconf write $key "$delay"
        fi
      }
      set_delay
      gdbus monitor --system --dest org.freedesktop.UPower \
        --object-path /org/freedesktop/UPower | while read -r _; do set_delay; done
    '';
  };
  # GNOME's idle suspend runs both on the GDM login screen and in the session:
  # never on the charger, and on battery after 2 minutes, when the screen
  # turns off, like macOS on mba0.
  # mkBefore puts these ahead of GDM's greeter defaults, which take precedence
  # otherwise. A change in GNOME Settings > Power still overrides the user one.
  programs.dconf.profiles =
    let
      idleSuspend = {
        settings."org/gnome/settings-daemon/plugins/power" = {
          sleep-inactive-ac-type = "nothing";
          sleep-inactive-battery-type = "suspend";
          sleep-inactive-battery-timeout = lib.gvariant.mkInt32 120;
        };
      };
    in
    {
      gdm.databases = lib.mkBefore [ idleSuspend ];
      user.databases = lib.mkBefore [ idleSuspend ];
    };

  # The NixOS release this machine was installed with. It sets the defaults
  # for stateful data (database versions, file locations), so change it only
  # after migrating that data.
  system.stateVersion = "26.11";
}
