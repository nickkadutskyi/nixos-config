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
    theme = lib.mkOption {
      type = lib.types.enum (lib.attrNames cfg.themes);
      description = "Name of the theme from `themes` to use.";
    };
  };

  config = lib.mkIf cfg.enable {
    home.packages = [ pkgs.markdown-preview ];
    xdg.configFile = {
      "markdown-preview/config.json".text = builtins.toJSON { inherit (cfg) theme; };
    }
    // lib.mapAttrs' (name: file: lib.nameValuePair "markdown-preview/themes/${name}.css" { source = file; }) cfg.themes;
  };
}
