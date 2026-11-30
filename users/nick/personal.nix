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
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
in
{
  #---------------------------------------------------------------------
  # Services and Modules
  #---------------------------------------------------------------------
  tools.development.enable = true;
  # Web Development
  tools.development.web.enable = true;

  #---------------------------------------------------------------------
  # Packages
  #---------------------------------------------------------------------
  home.packages = [
    # ----------------------------------------------------------------
    # Tooling
    # ----------------------------------------------------------------
    pkgs._1password-cli
    pkgs.emmylua-ls
    # Reformats Lua code
    pkgs.stylua
    # Provides vscode-css-language-server vscode-eslint-language-server
    # vscode-html-language-server vscode-json-language-server
    # vscode-markdown-language-server
    pkgs.vscode-langservers-extracted
    # `switch` to apply nixos-config-private on this machine (asks for sudo itself)
    pkgs.switch
  ];
  #---------------------------------------------------------------------
  # SSH
  #---------------------------------------------------------------------
  # Hosts come from conf.d, which nixos-config-private fills (it holds IPs,
  # ports and client servers). Keys live in 1Password; IdentityFile lists the
  # public halves so ssh offers only those, through 1Password's agent.
  programs.ssh = {
    includes = [ "conf.d/*" ];
    settings = {
      # Has to come first to set IdentityAgent. Over SSH (SSH_CONNECTION) use
      # the forwarded agent instead of this machine's 1Password, which would
      # wait for approval on a screen nobody is looking at. NO1P forces the
      # same, with the private keys on disk.
      "no1p" = lib.hm.dag.entryBefore [ "all" ] {
        header = "Match host * exec \"[ ! -z \\\"\$NO1P\\\" -o ! -z \\\"\$SSH_CONNECTION\\\" ]\"";
        IdentityFile = [
          "${homeDir}/.ssh/${machine}"
          "${homeDir}/.ssh/EPDS"
          "${homeDir}/.ssh/CUTN"
        ];
        IdentityAgent = "SSH_AUTH_SOCK";
      };
      "all" = {
        header = "Host *";
        IdentityFile = [
          "${./ssh + "/${machine}.pub"}"
          "${./ssh/EPDS.pub}"
          "${./ssh/CUTN.pub}"
        ];
        IdentityAgent =
          if isDarwin then
            "${homeDir}/Library/Group\\ Containers/2BUA8C4S2C.com.1password/t/agent.sock"
          else
            "${homeDir}/.1password/agent.sock";
      };
    };
  };

  # ~/.ssh/conf.d used to be a symlink into iCloud. Home Manager checks the new
  # per-file links through it before cleaning up old links, so it wrote them
  # into the iCloud folder instead (moving the originals to *.hm-backup).
  # Remove the old directory symlink first; a real directory is left alone.
  # Can go once every machine has switched past this.
  home.activation.removeOldSshConfDLink = lib.hm.dag.entryBefore [ "checkLinkTargets" ] ''
    if [ -L "$HOME/.ssh/conf.d" ]; then
      run rm "$HOME/.ssh/conf.d"
    fi
  '';

  xdg.configFile = {
    "1Password/ssh/agent.toml".text = import ./1p/ssh/agent.nix { inherit machine; };
    "ghostty/config".text = import ./ghostty/config.nix { inherit isDarwin; };
    "ghostty/themes" = {
      source = ./ghostty/themes;
      recursive = true;
    };
  };
}
