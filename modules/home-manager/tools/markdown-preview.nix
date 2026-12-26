{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.tools.markdown-preview;
in
{
  options.tools.markdown-preview = {
    enable = lib.mkEnableOption "`markdown-preview`, which draws Markdown files in the terminal with Ladybird";
    themes = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      description = ''
        CSS file of each theme. All of them are installed, so
        `markdown-preview --theme NAME` can try one without a switch.
      '';
    };
    fonts = lib.mkOption {
      type = lib.types.listOf lib.types.package;
      default = [ ];
      description = ''
        Packages with fonts for the themes. A theme loads a font file from
        /_/fonts/NAME, so the fonts don't have to be installed.
      '';
    };
    theme = lib.mkOption {
      type = lib.types.enum (lib.attrNames cfg.themes);
      description = "Name of the theme from `themes` to use.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.markdown-preview ];
    xdg.configFile = {
      # services.tool-theme links `appearance` to one of these, and open previews
      # follow it
      "markdown-preview/appearance-light".text = "light";
      "markdown-preview/appearance-dark".text = "dark";
      "markdown-preview/config.json".text = builtins.toJSON { inherit (cfg) theme; };
      "markdown-preview/fonts".source = pkgs.runCommand "markdown-preview-fonts" { } ''
        mkdir $out
        for package in ${lib.escapeShellArgs cfg.fonts}; do
          find -L $package/share/fonts -type f -exec ln -sf -t $out {} +
        done
      '';
    }
    // lib.mapAttrs' (name: file: lib.nameValuePair "markdown-preview/themes/${name}.css" { source = file; }) cfg.themes;
  };
}
