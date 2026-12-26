{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.services.tool-theme;
  inherit (pkgs.stdenv.hostPlatform) isDarwin isLinux;

  homeDir = config.home.homeDirectory;
  # Helper to convert relative paths to absolute
  toAbsPath = filePath: if lib.hasPrefix "/" filePath then filePath else "${homeDir}/${filePath}";
  # Helper function to check if a file exists or is managed by home-manager
  fileExistsOrManaged =
    filePath:
    let
      # Convert relative path to absolute
      absPath = toAbsPath filePath;
      # Check if file is managed by home-manager via xdg.configFile or home.file
      managedViaXdgConfig = config.xdg.configFile ? ${lib.removePrefix "${config.xdg.configHome}/" absPath};
      managedViaHomeFile = config.home.file ? ${lib.removePrefix "${homeDir}/" absPath};
    in
    {
      inherit absPath;
      exists = builtins.pathExists absPath;
      managed = managedViaXdgConfig || managedViaHomeFile;
    };
  # Helper function to validate tool configuration
  validateToolConfig =
    toolName: toolCfg:
    let
      lightCheck = fileExistsOrManaged toolCfg.lightThemePath;
      darkCheck = fileExistsOrManaged toolCfg.darkThemePath;
    in
    {
      inherit toolName;
      valid = (lightCheck.exists || lightCheck.managed) && (darkCheck.exists || darkCheck.managed);
      lightTheme = lightCheck;
      darkTheme = darkCheck;
    };

  # Generate warnings for invalid configurations
  generateWarnings =
    let
      toolValidations = mapAttrsToList (name: value: validateToolConfig name value) cfg.tools;
      invalidTools = filter (v: !v.valid) toolValidations;
      makeWarning =
        v:
        let
          missingFiles =
            [ ]
            ++ optional (!v.lightTheme.exists && !v.lightTheme.managed) "light theme (${v.lightTheme.absPath})"
            ++ optional (!v.darkTheme.exists && !v.darkTheme.managed) "dark theme (${v.darkTheme.absPath})";
        in
        "tool-theme: ${v.toolName} theme switching disabled - missing files: ${concatStringsSep ", " missingFiles}";
    in
    map makeWarning invalidTools;

  # Filter only valid tools for script generation
  validTools =
    let
      toolValidations = mapAttrsToList (name: value: validateToolConfig name value) cfg.tools;
    in
    filter (v: v.valid) toolValidations;

  # Generate theme switching script content
  scriptContent =
    let

      # Generate switching logic for each valid tool
      generateToolSwitch =
        v:
        let
          toolCfg = cfg.tools.${v.toolName};
          mainPath = toAbsPath toolCfg.mainConfigPath;
          lightPath = toAbsPath toolCfg.lightThemePath;
          darkPath = toAbsPath toolCfg.darkThemePath;
        in
        ''
          # Sets ${v.toolName} theme
          if [ "$SYSTEM_THEME" = "dark" ]; then
            ${pkgs.coreutils}/bin/ln -sf "${darkPath}" "${mainPath}"
          else
            ${pkgs.coreutils}/bin/ln -sf "${lightPath}" "${mainPath}"
          fi
        ''
        + optionalString (toolCfg.onSwitch != null) ''
          ${toolCfg.onSwitch}
        '';

      toolSwitches = concatMapStringsSep "\n" generateToolSwitch validTools;
    in
    # bash
    ''
      # Get current system theme
      SYSTEM_THEME=$([ "$DARKMODE" = "1" ] && echo "dark" || echo "light")

      ${toolSwitches}
    '';

  scriptPath = toString (pkgs.writeShellScript "tool-theme.sh" scriptContent);
  gnomeTheme = pkgs.writeShellScript "gnome-tool-theme" ''
    # Activation can run outside the graphical session's environment.
    export GIO_EXTRA_MODULES="${pkgs.dconf.lib}/lib/gio/modules:''${GIO_EXTRA_MODULES:-}"
    export XDG_DATA_DIRS="${pkgs.gsettings-desktop-schemas}/share/gsettings-schemas/${pkgs.gsettings-desktop-schemas.name}:''${XDG_DATA_DIRS:-}"
    gsettings=${pkgs.glib.bin}/bin/gsettings
    key=(org.gnome.desktop.interface color-scheme)

    apply_theme() {
      if [[ "$1" == *prefer-dark* ]]; then
        DARKMODE=1 ${scriptPath}
      else
        DARKMODE=0 ${scriptPath}
      fi
    }

    apply_theme "$("$gsettings" get "''${key[@]}")"
    if [[ "$1" == --monitor ]]; then
      "$gsettings" monitor "''${key[@]}" | while IFS= read -r change; do
        apply_theme "$change"
      done
    fi
  '';
  cmdPath = toString (lib.getExe pkgs.dark-mode-notify);
in
{
  options.services.tool-theme = {
    enable = mkEnableOption "automatic theme switching for configured tools based on macOS or GNOME appearance";

    tools = mkOption {
      type = types.attrsOf (
        types.submodule {
          options = {
            mainConfigPath = mkOption {
              type = types.str;
              description = "Path to the main config file (relative to home directory or absolute). This will be symlinked to either light or dark theme.";
              example = ".config/fzf/fzfrc";
            };

            lightThemePath = mkOption {
              type = types.str;
              description = "Path to the light theme file (relative to home directory or absolute).";
              example = ".config/fzf/light.fzfrc";
            };

            darkThemePath = mkOption {
              type = types.str;
              description = "Path to the dark theme file (relative to home directory or absolute).";
              example = ".config/fzf/dark.fzfrc";
            };

            onSwitch = mkOption {
              type = types.nullOr types.lines;
              default = null;
              description = "Optional shell commands to run after switching themes for this tool.";
              example = ''
                # Reload tool configuration
                killall -USR1 mytool
              '';
            };
          };
        }
      );
      default = {
        btop = {
          mainConfigPath = "${config.xdg.configHome}/btop/themes/jb.theme";
          lightThemePath = "${config.xdg.configHome}/btop/themes/jb-light.theme";
          darkThemePath = "${config.xdg.configHome}/btop/themes/jb-dark.theme";
          onSwitch = ''
            ${if isDarwin then "/usr/bin/pkill" else "${pkgs.procps}/bin/pkill"} -USR2 -u "$UID" -x btop || true
          '';
        };
        process-compose = {
          mainConfigPath = "${config.xdg.configHome}/process-compose/jb-active.yaml";
          lightThemePath = "${config.xdg.configHome}/process-compose/jb-light.yaml";
          darkThemePath = "${config.xdg.configHome}/process-compose/jb-dark.yaml";
        };
        # Used when the terminal doesn't tell its background, see pkgs/rom
        rom = {
          mainConfigPath = "${config.xdg.configHome}/rom/theme.toml";
          lightThemePath = "${config.xdg.configHome}/rom/jb-light.toml";
          darkThemePath = "${config.xdg.configHome}/rom/jb-dark.toml";
        };
        hunk = {
          mainConfigPath = "${config.xdg.configHome}/hunk/config-active.toml";
          lightThemePath = "${config.xdg.configHome}/hunk/config-light.toml";
          darkThemePath = "${config.xdg.configHome}/hunk/config-dark.toml";
        };
        fzf = {
          mainConfigPath = "${config.xdg.configHome}/fzf/fzfrc";
          lightThemePath = "${config.xdg.configHome}/fzf/light.fzfrc";
          darkThemePath = "${config.xdg.configHome}/fzf/dark.fzfrc";
        };
        zsh-hist-sub = {
          mainConfigPath = "${config.xdg.configHome}/zsh/zsh-hist-sub-theme";
          lightThemePath = "${config.xdg.configHome}/zsh/zsh-hist-sub-light";
          darkThemePath = "${config.xdg.configHome}/zsh/zsh-hist-sub-dark";
        };
        zsh-theme = {
          mainConfigPath = "${config.xdg.configHome}/zsh/zsh-theme-theme";
          lightThemePath = "${config.xdg.configHome}/zsh/zsh-theme-light";
          darkThemePath = "${config.xdg.configHome}/zsh/zsh-theme-dark";
        };
        grep = {
          mainConfigPath = "${config.xdg.configHome}/grep/grep-theme";
          lightThemePath = "${config.xdg.configHome}/grep/grep-colors-light";
          darkThemePath = "${config.xdg.configHome}/grep/grep-colors-dark";
        };
        ripgrep = {
          mainConfigPath = "${config.xdg.configHome}/ripgrep/.ripgreprc";
          lightThemePath = "${config.xdg.configHome}/ripgrep/.ripgreprc-light";
          darkThemePath = "${config.xdg.configHome}/ripgrep/.ripgreprc-dark";
        };
      }
      // optionalAttrs config.tools.markdown-preview.enable {
        markdown-preview = {
          mainConfigPath = "${config.xdg.configHome}/markdown-preview/appearance";
          lightThemePath = "${config.xdg.configHome}/markdown-preview/appearance-light";
          darkThemePath = "${config.xdg.configHome}/markdown-preview/appearance-dark";
        };
      };
      description = "Configuration for tools that should have automatic theme switching.";
      example = literalExpression /* nix */ ''
        {
          fzf = {
            mainConfigPath = ".config/fzf/fzfrc";
            lightThemePath = ".config/fzf/light.fzfrc";
            darkThemePath = ".config/fzf/dark.fzfrc";
          };
        }
      '';
    };
  };

  config = mkIf cfg.enable {
    warnings = generateWarnings;
    systemd.user.services.tool-theme = mkIf isLinux {
      Unit = {
        Description = "Follow GNOME appearance for command-line tools";
        PartOf = [ "graphical-session.target" ];
        After = [ "graphical-session-pre.target" ];
      };
      Service = {
        ExecStart = "${gnomeTheme} --monitor";
        Restart = "always";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # The agent applies the theme only when it starts and when the appearance
    # changes, and a switch doesn't restart it, so apply the current
    # appearance on every activation too.
    home.activation.toolTheme = mkIf (validTools != [ ]) (
      lib.hm.dag.entryAfter [ "linkGeneration" ] (
        if isLinux then
          ''
            run ${gnomeTheme}
          ''
        else
          ''
            if [ "$(/usr/bin/defaults read -g AppleInterfaceStyle 2>/dev/null)" = "Dark" ]; then
              run env DARKMODE=1 ${scriptPath}
            else
              run env DARKMODE=0 ${scriptPath}
            fi
          ''
      )
    );

    launchd.agents.tool-theme-helper = mkIf (isDarwin && validTools != [ ]) {
      enable = true;
      config = {
        ProgramArguments = [
          "/bin/zsh"
          "-c"
          "/bin/wait4path ${cmdPath} && ${cmdPath} ${scriptPath}"
        ];
        KeepAlive = true;
        RunAtLoad = true;
      };
    };
  };
}
