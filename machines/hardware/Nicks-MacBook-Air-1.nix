# Started as nixos-generate-config output for this MacBook and edited since,
# so don't regenerate over it.
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  boot.initrd.availableKernelModules = [
    "xhci_pci"
    "nvme"
    "usbhid"
    "usb_storage"
    "sd_mod"
  ];
  boot.initrd.kernelModules = [
    "wl"
    # Disconnecting the battery resets the hardware clock to 2017, and Tailscale
    # can't connect with a clock that far off. systemd restores the last saved
    # time at boot, but loading this clock driver sets the time from the
    # hardware again. Load it here, before the saved time is restored.
    "rtc_cmos"
  ];
  boot.kernelModules = [
    "kvm-intel"
    "wl"
  ];
  boot.extraModulePackages = [ config.boot.kernelPackages.broadcom_sta ];
  # The Wi-Fi card needs broadcom_sta, which nixpkgs marks insecure. Its name
  # embeds the kernel version, so match the package name to survive kernel bumps.
  nixpkgs.config.allowInsecurePredicate = pkg: lib.getName pkg == "broadcom-sta";

  fileSystems."/" = {
    device = "/dev/mapper/luks-55080c20-1b50-4a47-a99c-78db67482bc7";
    fsType = "ext4";
  };

  boot.initrd.luks.devices."luks-55080c20-1b50-4a47-a99c-78db67482bc7" = {
    device = "/dev/disk/by-uuid/55080c20-1b50-4a47-a99c-78db67482bc7";
    # Pass TRIM through to the SSD so fstrim.timer reaches the root filesystem.
    allowDiscards = true;
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/6D4D-AB1A";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };

  swapDevices = [
    {
      device = "/dev/mapper/luks-3f43ec5d-e1b1-4e37-b8a5-3eef888b9d29";
      # Swap sends no discards without this, so the LUKS allowDiscards in
      # Nicks-MacBook-Air-1.nix would pass nothing through.
      discardPolicy = "both";
    }
  ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
