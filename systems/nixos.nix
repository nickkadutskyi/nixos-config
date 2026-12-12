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
{
  # Add ~/.local/bin to PATH
  environment.localBinInPath = true;

  environment.systemPackages = [
    pkgs.neovim-nightly
    pkgs.ghostty.terminfo
  ];

  # Since we're using zsh as our shell
  programs.zsh.enable = true;

  users.users.nick = {
    isNormalUser = true;
    home = "/home/nick";
    extraGroups = [ "wheel" ];
    shell = pkgs.zsh;
  };

  # SSH with keys only, like the Macs in systems/darwin.nix. NixOS otherwise
  # allows password and keyboard-interactive logins.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };
}
