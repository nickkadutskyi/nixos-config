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
  # Coding agents built by numtide, updated several times a day.
  llmAgents = inputs.llm-agents.packages.${pkgs.stdenv.hostPlatform.system};
  # The personal machines, by the name they have everywhere, also as Rex hosts.
  personalMachines = [
    "mba0"
    "mba1"
    "mini0"
  ];
in
{
  #---------------------------------------------------------------------
  # Services and Modules
  #---------------------------------------------------------------------
  tools.development.enable = true;
  # Web Development
  tools.development.web.enable = true;
  # Draws Markdown in the terminal, also for :MarkdownPreview in Neovim. Each
  # theme is a CSS file in ./markdown-preview; `theme` picks the one to use.
  tools.markdown-preview = {
    enable = true;
    theme = "intellij-manuscript";
    themes = {
      github = ./markdown-preview/github.css;
      ia-writer-quattro = ./markdown-preview/ia-writer-quattro.css;
      intellij = pkgs.concatText "intellij.css" [
        ./markdown-preview/intellij.css
        ./markdown-preview/intellij-colors.css
      ];
      # The layout and text of iA Writer with the colors and code of IntelliJ
      intellij-manuscript = pkgs.concatText "intellij-manuscript.css" [
        ./markdown-preview/ia-writer-quattro.css
        ./markdown-preview/intellij-colors.css
        ./markdown-preview/intellij-manuscript.css
      ];
    };
    fonts = [
      pkgs.ia-writer-mono
      pkgs.ia-writer-quattro
      pkgs.jetbrains-mono
      pkgs.mona-sans
    ];
  };

  #---------------------------------------------------------------------
  # Packages
  #---------------------------------------------------------------------
  home.packages = [
    # ----------------------------------------------------------------
    # Tooling
    # ----------------------------------------------------------------
    pkgs._1password-cli
    pkgs.emmylua-ls
    pkgs.nib # Nix linter and language server, from its own flake
    # Reformats Lua code
    pkgs.stylua
    # Provides vscode-css-language-server vscode-eslint-language-server
    # vscode-html-language-server vscode-json-language-server
    # vscode-markdown-language-server
    pkgs.vscode-langservers-extracted
    # `switch` to apply nixos-config-private on this machine (asks for sudo itself)
    pkgs.switch
    # Stage 2 of a new machine, and SOPS with the admin key (see pkgs/)
    pkgs.personal-setup
    pkgs.sops-edit
    pkgs.sops-enroll
    pkgs.nerd-fonts.jetbrains-mono

    # ----------------------------------------------------------------
    # Coding agents (Claude Code and Codex are under "Coding agents" below;
    # the apps, Amp and Grok Build come from Homebrew in
    # systems/darwin-personal.nix)
    # ----------------------------------------------------------------
    llmAgents.antigravity-cli
    llmAgents.hunk # configured in tools.development
    # Skills only from ~/.agents/skills, which nixos-config-private fills. By
    # default it also reads Claude Code's folder, with skills made for Claude.
    (pkgs.symlinkJoin {
      inherit (llmAgents.opencode) name meta;
      paths = [ llmAgents.opencode ];
      nativeBuildInputs = [ pkgs.makeWrapper ];
      postBuild = ''
        wrapProgram $out/bin/opencode --set OPENCODE_DISABLE_CLAUDE_CODE_SKILLS 1
      '';
    })

    # ----------------------------------------------------------------
    # Cloud CLIs
    # ----------------------------------------------------------------
    pkgs.awscli2
    pkgs.google-cloud-sdk
  ];
  #---------------------------------------------------------------------
  # SSH
  #---------------------------------------------------------------------
  # Hosts come from conf.d, which nixos-config-private fills (it holds IPs,
  # ports and client servers). Keys live in 1Password; IdentityFile lists the
  # public halves, and IdentitiesOnly makes ssh offer only those, so a client's
  # key goes only to that client's servers (conf.d names it as
  # ~/.ssh/pub/<key>.pub) and every other host sees just the machine keys.
  home.file.".ssh/pub".source = ./ssh;
  programs.ssh = {
    # First, so these hosts win over Rex's includes: ssh keeps the first value.
    includes = lib.mkBefore [ "conf.d/*" ];
    settings = {
      # Has to come first to set IdentityAgent. Over SSH (SSH_CONNECTION) use
      # the forwarded agent instead of this machine's 1Password, which would
      # wait for approval on a screen nobody is looking at. NO1P forces the
      # same, with the private keys on disk.
      "no1p" = lib.hm.dag.entryBefore [ "all" ] {
        header = "Match host * exec \"[ ! -z \\\"\$NO1P\\\" -o ! -z \\\"\$SSH_CONNECTION\\\" ]\"";
        IdentityFile = [ "${homeDir}/.ssh/${machine}" ];
        IdentityAgent = "SSH_AUTH_SOCK";
      };
      "all" = lib.hm.dag.entryAfter [ "rex-forwarded-agent" ] {
        header = "Host *";
        IdentitiesOnly = true;
        # This machine's key, then the others': a forwarded agent holds the key
        # of the machine it comes from, and ssh skips keys the agent lacks.
        IdentityFile = map (m: "${homeDir}/.ssh/pub/${m}.pub") ([ machine ] ++ lib.remove machine personalMachines);
        IdentityAgent =
          if isDarwin then
            "${homeDir}/Library/Group\\ Containers/2BUA8C4S2C.com.1password/t/agent.sock"
          else
            "${homeDir}/.1password/agent.sock";
      };
    };
  };

  #---------------------------------------------------------------------
  # Rex SSH agent forwarding
  #---------------------------------------------------------------------
  # Working in a Rex session on another personal machine, ssh and commit
  # signing there ask 1Password on the machine you sit at, so approvals show up
  # where you are. Only the Macs run the Rex app that sessions are used from;
  # every personal machine accepts the forwarded agent.
  services.rex-ssh-agent = {
    label = machine;
    forward = {
      enable = isDarwin;
      to = personalMachines;
    };
    receive = {
      enable = true;
      # In an iOS-owned Rex pane, use the paired phone for signing and
      # direct GitHub connections. See rex/README.md for setup.
      silo = true;
      # The commit signing key; only 1Password has it.
      key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUOOm/kpbXdO0Zg7XzDK3W67QUCZ/jutXK8w+pgoZqq";
    };
  };

  #---------------------------------------------------------------------
  # Coding agents
  #---------------------------------------------------------------------
  # Every agent gets agents/AGENTS.md as its global instructions. Claude Code
  # also gets agents/CLAUDE.md, about the jj workspaces that only it uses.
  home.file.".gemini/config/AGENTS.md".source = ./agents/AGENTS.md; # Antigravity
  home.file.".grok/AGENTS.md".source = ./agents/AGENTS.md;
  # Grok Build would read ~/.claude/CLAUDE.md as well.
  home.sessionVariables.GROK_CLAUDE_AGENTS_ENABLED = "false";

  # Claude Code and Rex also write to ~/.claude/settings.json, so the hooks are
  # merged into it on each switch instead of replacing the file.
  programs.claude-code = {
    enable = true;
    package = llmAgents.claude-code;
    context = lib.concatMapStringsSep "\n" builtins.readFile [
      ./agents/AGENTS.md
      ./agents/CLAUDE.md
    ];
    mutableSettings = true;
    settings.hooks =
      let
        run = action: [
          {
            hooks = [
              {
                type = "command";
                command = "${lib.getExe pkgs.claude-worktree} ${action}";
              }
            ];
          }
        ];
      in
      {
        WorktreeCreate = run "create";
        WorktreeRemove = run "remove";
      };
  };

  # The app keeps writing to ~/.codex/config.toml (project trust, plugins, MCP
  # servers), so these keys are merged into it on each switch instead of
  # replacing the file.
  programs.codex = {
    enable = true;
    package = llmAgents.codex;
    context = ./agents/AGENTS.md;
    mutableSettings = true;
    settings = {
      approval_policy = "on-request";
      approvals_reviewer = "auto_review";
      sandbox_mode = "workspace-write";
    };
  };

  # shared.nix links ~/.config/nvim to this checkout, which Nix doesn't create.
  home.activation.nvimProjectCheck = lib.hm.dag.entryAfter [ "linkGeneration" ] /* bash */ ''
    if [[ ! -d "${homeDir}/Developer/nvim" ]]; then
      warnEcho "Neovim has no config because ${homeDir}/Developer/nvim is missing. Get it with:"
      warnEcho "  jj git clone --colocate git@github.com:nickkadutskyi/nvim.git ${homeDir}/Developer/nvim"
    fi
  '';

  xdg.configFile = {
    "amp/AGENTS.md".source = ./agents/AGENTS.md;
    # Without its own file, OpenCode reads ~/.claude/CLAUDE.md.
    "opencode/AGENTS.md".source = ./agents/AGENTS.md;
    "1Password/ssh/agent.toml".text = import ./1p/ssh/agent.nix { inherit machine; };
    "ghostty/config".text = import ./ghostty/config.nix { inherit isDarwin; };
    "ghostty/themes" = {
      source = ./ghostty/themes;
      recursive = true;
    };
  };
}
