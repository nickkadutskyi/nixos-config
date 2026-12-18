{
  config,
  lib,
  pkgs,

  inputs,
  machine,
  system,
  user,
  isWSL,
  ...
}:
let
  homeDir = config.home.homeDirectory;
in
{
  services.tool-theme.enable = true;

  home.shellAliases = {
    pbcopy = "xclip";
    pbpaste = "xclip -o";
  };

  #---------------------------------------------------------------------
  # Programs
  #---------------------------------------------------------------------
  programs.git = {
    settings = {
      gpg = {
        # 1Password is used for signing using ssh key; rex-ssh-agent's signer
        # replaces it where it receives forwarded agents
        ssh.program = lib.mkDefault "${lib.getExe' pkgs._1password-gui "op-ssh-sign"}";
      };
    };
  };

  dconf.settings = {
    "org/gnome/desktop/wm/preferences" = {
      # button-layout = "close,maximize:menu";
      button-layout = "close:menu";
    };
  };
}
