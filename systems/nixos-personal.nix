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
  environment.systemPackages = [
    pkgs._1password-gui
    pkgs._1password-cli
    pkgs.google-chrome
    pkgs.ghostty
  ];

  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    # Certain features, including CLI integration and system authentication support,
    # require enabling PolKit integration on some desktop environments (e.g. Plasma).
    polkitPolicyOwners = [ "nick" ];
  };
}
