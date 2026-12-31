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

  # Muse Glimmer 1.5 for the tailnet, at http://mini0:8080.
  services.llama-cpp = {
    enable = true;
    shareOnTailnet = true;
    model = rec {
      repository = "unsloth/Muse-Glimmer-1.5-30B-GGUF";
      revision = "3fd47b689ebdc2e160b537717cae869a85e1811a";
      main = "Muse-Glimmer-1.5-30B-UD-Q4_K_XL.gguf";
      files = {
        ${main} = "638bff03d01a73b9a6efb869f8044e629f42664e947d1fc41956cdc192d584fa";
        "dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf" = "06617fd223cfaaa9ced6eb06d926a63e28b91f3ddfe9601de39933203f0e4be9";
      };
    };
    settings = {
      alias = "muse-glimmer";
      # Answer only at this address and localhost, so other websites open in a
      # browser on the tailnet can't use it.
      cors-origins = "http://mini0:8080";
      parallel = 1;
      # The same as Qwen4 on kb-rog0. Here it doesn't slow the model down,
      # because all of it fits in the Mac's memory: about 18 GB together.
      ctx-size = 256000;
      cache-type-k = "q8_0";
      cache-type-v = "q8_0";
      # The model leaves memory after 8 hours without requests, and the next
      # request loads it again. That also deletes what it has read, so a long
      # session then takes minutes to continue. 8 hours keep it through the day
      # and free the memory at night.
      sleep-idle-seconds = 8 * 3600;
      # A small model that predicts the next tokens. 7 at a time was the fastest
      # of what was measured on this Mac.
      model-draft = "dflash-Muse-Glimmer-1.5-30B-Q4_K_M.gguf";
      spec-type = "draft-dflash";
      spec-draft-n-max = 7;
    };
  };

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
      "fuse-t"
      "hhkb"
      "jetbrains-toolbox"
      "steam"
      "veracrypt-fuse-t"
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
