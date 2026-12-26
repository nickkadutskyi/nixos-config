{ config, lib, ... }:
let
  rexBinDirInit = ''
    if [ -n "$REX_BIN_DIR" ]; then
      export PATH="$REX_BIN_DIR:$PATH"
    fi
  '';
in
{
  xdg.configFile = {
    "rex/init.lua".text =
      lib.replaceStrings
        [
          ''"@themeDirectory@"''
          ''"@sshAgentClaim@"''
        ]
        [
          (builtins.toJSON "${config.xdg.configHome}/rex/themes")
          (builtins.toJSON config.services.rex-ssh-agent.forward.claim)
        ]
        (builtins.readFile ./init.lua);
    "rex/themes" = {
      # Rex imports Ghostty themes directly; keep one source of truth.
      source = ../ghostty/themes;
      recursive = true;
    };
  };

  # Rex prepends its server's bin directory to PATH and exports REX_BIN_DIR,
  # but nix-darwin's shell init resets PATH afterwards. Restore it last so the
  # `rex` matching the running server wins. Not home.sessionPath: outside Rex
  # the variable is empty and would add an empty PATH entry.
  # https://www.superlogical.com/rex/docs/automate/cli#path
  programs.zsh.initContent = lib.mkOrder 2000 rexBinDirInit;
  programs.bash.initExtra = lib.mkOrder 2000 rexBinDirInit;

  # Rex 1.0.1 (2276) keeps appearance in UserDefaults, not init.lua.
  # These are app-private keys; recheck them when upgrading Rex. Only values
  # that differ from Rex's built-in defaults are listed.
  targets.darwin.defaults."com.superlogical.rex" = {
    # Preserve the enabled experimental features from Rex's local preferences.
    "rex.developer-mode-enabled" = true;
    "Workspace.experiments.terminalGridAnchor" = "bottom";
    "Workspace.experiments.usesNewQuickSwitcher" = true;
    "Workspace.cursorShadersEnabled" = false;

    "Workspace.animationStyle" = "natural";
    "Workspace.interfaceStyle" = "blendTheme";
    "Workspace.tintsPanesWithProgramBackground" = false;
    "Workspace.showsActivePaneBorder" = true;
    "Workspace.inactivePaneContentOpacity" = 0.9;
    "Workspace.inactivePaneSurfaceOpacity" = 1.0;
    "Workspace.hiddenPaneButtons" = [
      "splitDown"
      "splitRight"
      "zoom"
    ];
    "Workspace.hiddenChromeButtons" = [ "commandPalette" ];
    "Workspace.tabsFillAvailableSpace" = true;
    "Workspace.tabIconColorMode" = "activeTabs";
    "Workspace.prefersGeneratedTitles" = false;
    "Workspace.terminalFontName" = "TX-02";
    "Workspace.terminalFontStyle" = "Retina";
    "Workspace.terminalFallbackFontNames" = [ "Symbols Nerd Font" ];
    "Workspace.terminalFontPointSize" = 14.0;
    "Workspace.terminalCellHeightPercent" = 30.0;
    "Workspace.terminalAllowsLigatures" = false;
    "Workspace.terminalImproveTextContrast" = false;
    "Workspace.terminalOptionKeyBehavior" = "leftActsAsAlt";
    # Each machine sets its own terminalPaddingX and terminalPaddingY.
    "Workspace.terminalPaddingColor" = "background";
    # Ghostty uses the standard extended palette, not Rex's generated one.
    "Workspace.lightUsesExtendedThemePalette" = false;
    "Workspace.darkUsesExtendedThemePalette" = false;

    "Workspace.sshAgentChoice" = "1password";
    "rex.agents.names-sessions" = true;

    # rex-ssh-agent's forwarder finds this machine's app by it.
    "rex.client.label" = config.services.rex-ssh-agent.label;
    # Off, because it lets every server the app is connected to act in it: send
    # keys, open URLs, start sessions. x2400 and karinas-laptop must not reach
    # back into the personal machines.
    "rex.client.remoteControl" = false;
    "rex.server.web-client-origin-patterns" = [ "https://rex.superlogical.com" ];
    # Each machine sets its own rex.server.tailnet-hostname.
    "rex.server.tailnet-enabled" = true;
  };
}
