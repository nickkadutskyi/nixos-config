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
  syncPanelBacklight = pkgs.writeShellScript "sync-panel-backlight" ''
    read -r _ lid_state < /proc/acpi/button/lid/LID/state || exit 1
    # Change the backlight power without losing the selected brightness.
    case "$lid_state" in
      closed) printf '4\n' > /sys/class/backlight/intel_backlight/bl_power ;;
      open) printf '0\n' > /sys/class/backlight/intel_backlight/bl_power ;;
    esac
  '';
in
{
  imports = [
    ./hardware/Server-ThinkPad-x240-0.nix
    ./shared.nix
  ];

  boot.initrd.luks = {
    devices = {
      rootfs = {
        name = "rootfs";
        # The x2400/install target formats the LUKS container with this UUID.
        device = "/dev/disk/by-uuid/8024f4f3-6d2b-4989-8d27-8b66b3865aa8";
        # Pass TRIM through to the SSD so fstrim.timer reaches it; without it
        # the drive's write amplification and write latency climb.
        allowDiscards = true;
      };
    };
    forceLuksSupportInInitrd = true;
  };
  # Root lives on LVM inside LUKS, so it only appears after the passphrase is
  # entered. Wait for it indefinitely instead of failing into emergency mode
  # after the default 90 seconds.
  fileSystems."/".options = [ "x-systemd.device-timeout=0" ];
  # Use the systemd-boot EFI boot loader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # The ESP is only 487 MB and each generation's kernel and initrd take about
  # 75 MB, so keep only a few boot entries.
  boot.loader.systemd-boot.configurationLimit = 3;

  # Prevent suspend and hibernate
  systemd.sleep.settings.Sleep = {
    AllowSuspend = "no";
    AllowHibernation = "no";
    AllowHybridSleep = "no";
    AllowSuspendThenHibernate = "no";
  };

  # Keep the server running regardless of the lid or power button.
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandlePowerKey = "ignore";
  };

  services.acpid = {
    enable = true;
    lidEventCommands = "exec ${syncPanelBacklight}";
  };
  # Apply the current state even when the server starts with the lid closed.
  systemd.services.acpid.serviceConfig.ExecStartPost = "${syncPanelBacklight}";

  boot.initrd = {
    availableKernelModules = [ "e1000e" ];
    network = {
      enable = true;
      # Drop the initrd's addresses and routes at switch-root. Otherwise its
      # DHCPv6 and SLAAC addresses and IPv6 default route stay on enp0s25,
      # where dhcpcd never manages them and lan-egress rejects all IPv6.
      flushBeforeStage2 = true;
      ssh = {
        enable = true;
        authorizedKeys = import ../lib/personal-keys.nix;
        hostKeys = [ "/etc/secrets/initrd/ssh_host_ed25519_key" ];
      };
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

  home-manager.users.${user} = {
    fonts.fontconfig.enable = false;
    # The SSH client's terminal renders prompt glyphs, not the server.
    home.sessionVariables.NERDFONT_ENABLED = "1";
  };

  # Ensure enp0s25 name persists by tying it to the MAC address
  services.udev.extraRules = ''
    SUBSYSTEM=="net", ACTION=="add", ATTR{address}=="28:d2:44:c9:08:04", NAME="enp0s25"
  '';

  networking = {
    interfaces = {
      enp0s25 = {
        # Enable DHCP for enp0s25
        useDHCP = true;
      };
    };
    # The home router's RAs carry a Route Information Option for the LAN /64
    # next to its on-link prefix. dhcpcd prefers the RIO, routes the LAN via
    # the router, and the router drops the replies to LAN peers (IPv6 SSH
    # from the Macs hangs until it falls back to IPv4). Ignore the RIO so the
    # prefix stays on-link, as the kernel would do on its own.
    # https://github.com/NetworkConfiguration/dhcpcd/issues/506
    dhcpcd.extraConfig = ''
      nooption nd_route_information
    '';
  };

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system - see https://nixos.org/manual/nixos/stable/#sec-upgrading for how
  # to actually do that.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.11"; # Did you read the comment?
}
