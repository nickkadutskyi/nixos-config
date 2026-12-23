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
  # "Prevent automatic sleeping when the display is off", so Rex and SSH can
  # always reach it.
  power.sleep.computer = "never";

  # Ethernet can keep its DHCP lease while the home ISP is down.
  launchd.daemons.network-failover = {
    script = builtins.readFile ./hotspot-gateway.sh + builtins.readFile ./network-failover.sh;
    path = [
      config.services.tailscale.package
      pkgs.jq
    ];
    serviceConfig = {
      RunAtLoad = true;
      StartInterval = 30;
      ProcessType = "Background";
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

  homebrew = {
    brews = [ "openssl@3" ];
    casks = [
      "adobe-creative-cloud"
      "dropbox"
      # Manages reading materials and e-books
      # "crossover" # keeping specific version instead of latest
      # Required by VeraCrypt on Apple Silicon to mount encrypted volumes
      # "fuse-t" # FIXME: this has an error in definition
      "hhkb"
      "jetbrains-toolbox"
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
