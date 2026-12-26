{
  config,
  lib,
  pkgs,

  inputs,
  machine,
  system,
  isWSL,
  user,
  ...
}:
let
  # Keep it cross-platform
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  isLinux = pkgs.stdenv.hostPlatform.isLinux;
  homeDir = config.home.homeDirectory;
in
{
  # This value determines the Home Manager release that your
  # configuration is compatible with. This helps avoid breakage
  # when a new Home Manager release introduces backwards
  # incompatible changes.
  #
  # You can update Home Manager without changing this value. See
  # the Home Manager release notes for a list of state version
  # changes in each release.
  home.stateVersion = "26.11";

  # Enables XDG Base Directory Specification support
  xdg.enable = true;

  #---------------------------------------------------------------------
  # Packages
  #---------------------------------------------------------------------

  # Packages I always want installed, but keep project specific packages
  # in their project specific flake.nix accessible via `nix develop`
  home.packages = [
    # ----------------------------------------------------------------
    # Tooling
    # ----------------------------------------------------------------
    pkgs.process-compose
    pkgs.bash-language-server
    pkgs.nixfmt # Reformats Nix code
    pkgs.nixd # Nix language server
    # Reformats shell script
    pkgs.shfmt

    # ----------------------------------------------------------------
    # Other Packages
    # ----------------------------------------------------------------

    # Simple, modern and secure encryption tool
    pkgs.age
    # Feature–rich alternative to ls
    pkgs.eza
    # Fuzzy finder
    pkgs.fzf
    pkgs.jq # Parses JSON
    # Previews Markdown in the terminal as `leaf`, also for :MarkdownPreview in Neovim
    pkgs.leaf-markdown-viewer
    pkgs.rom # Shows Nix build progress, e.g. in `make deploy`
    # Manages secrets
    pkgs.sops
    pkgs.tree-sitter
    # To watch commands. The patch keeps styles like ESC[0;32m (used by gh),
    # see https://github.com/sachaos/viddy/pull/208; drop it once that's released.
    (pkgs.viddy.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./viddy-combined-sgr.patch ];
    }))
  ];

  #---------------------------------------------------------------------
  # Env vars and dotfiles
  #---------------------------------------------------------------------

  home.sessionVariables = {
    LANG = "en_US.UTF-8";
    LC_CTYPE = "en_US.UTF-8";
    EDITOR = "nvim";
    VISUAL = "nvim";
    # Checks if any nerdfont is installed
    NERDFONT_ENABLED = lib.mkDefault (
      if lib.any (p: (p.meta.homepage or "") == "https://nerdfonts.com/") config.home.packages then "1" else "0"
    );
    STARSHIP_LOG = "error";
    ZSH_TAB_TITLE_PREFIX = "$([ $SSH_CONNECTION ] && echo \"[$USER@$HOST]\") ";
    HISTORY_SUBSTRING_SEARCH_HIGHLIGHT_FOUND = "fg=blue,bg=white,bold";
    GREP_COLORS = "mt=01;48;5;223:fn=38;5;16:ln=38;5;244:ms=01;48;5;223:mc=01;48;5;223:sl=0:cx=0:se=0";
    RIPGREP_CONFIG_PATH = "${config.xdg.configHome}/ripgrep/.ripgreprc";
  };

  home.sessionPath = [
    # User-specific executable files
    "$HOME/.local/bin"
    "$HOME/.local/scripts"
  ];

  home.shellAliases = {
    ll = "ls -lah";
    le = "eza -lag";
    vi = "nvim";
    vim = "nvim";
    view = "nvim";
    vimdiff = "nvim -d";
    # Git
    gbr = "git branch";
    gco = "git checkout";
    gd = "git diff";
    gl = "git log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(r) %C(bold blue)<%an>%Creset' --abbrev-commit --date=relative";
    gs = "git status";
    # Watches GitHub Actions runs. gh styles its table only on a terminal, so
    # force it with the real width, minus 1 for viddy's scrollbar.
    ghrw = "viddy -t -n 5 -b 'w=$(stty size </dev/tty 2>/dev/null | cut -d\" \" -f2); GH_FORCE_TTY=$((\${w:-120} - 1)) gh run list -L 7'";
    # IPs
    ip4 = "curl -4 icanhazip.com -s";
    ip6 = "curl -6 icanhazip.com -s";
    ipl =
      if isLinux then
        # Lists every address on each interface and marks with ● the one the
        # kernel uses as the source for traffic out of it.
        # bash
        ''
          ip -brief addr show scope global up | awk '
            function route(cmd, key,   line, f, n, i) {
              line = ""; cmd | getline line; close(cmd)
              n = split(line, f, " ")
              for (i = 1; i < n; i++) if (f[i] == key) return f[i + 1]
              return ""
            }
            BEGIN {
              c = "\033["; r = c "0m"; cyan = c "1;36m"; green = c "1;32m"; red = c "1;31m"
              purp = c "1;35m"; yel = c "1;33m"; dim = c "2m"
              def = route("ip route get 1.1.1.1 2>/dev/null", "dev")
            }
            {
              iface = $1; state = toupper($2)
              act4 = route("ip route get 1.1.1.1 oif " iface " 2>/dev/null", "src")
              act6 = route("ip -6 route get 2606:4700:4700::1111 oif " iface " 2>/dev/null", "src")
              n = 0; n4 = 0; n6 = 0; delete v4; delete v6
              for (i = 3; i <= NF; i++) {
                if ($i == "metric") { i++; continue }
                a = $i; sub(/\/.*/, "", a)
                if (a ~ /:/) v6[++n6] = a; else v4[++n4] = a
              }
              # Active IPv4 first, then the other IPv4, then IPv6 the same way.
              for (k = 1; k <= n4; k++) if (v4[k] == act4) list[++n] = v4[k]
              for (k = 1; k <= n4; k++) if (v4[k] != act4) list[++n] = v4[k]
              for (k = 1; k <= n6; k++) if (v6[k] == act6) list[++n] = v6[k]
              for (k = 1; k <= n6; k++) if (v6[k] != act6) list[++n] = v6[k]
              col = (state == "UP") ? green : (state == "UNKNOWN") ? yel : red
              s = col sprintf("%-7s", state) r
              for (k = 1; k <= n; k++) {
                a = list[k]
                p = (a == act4 || a == act6) ? purp a r " " green "●" r : dim a r
                if (k == 1) printf "%s%-10s%s  %s  %s", cyan, iface, r, s, p
                else printf "%21s%s", "", p
                if (k == 1 && iface == def) printf "  %s← default%s", yel, r
                printf "\n"
              }
            }'
        ''

      else if isDarwin then
        let
          iplSourceAddresses = pkgs.writeText "ipl-source-addresses.pl" /* perl */ ''
            # Prints the source addresses the kernel picks for IPv4 and IPv6 traffic
            # out of the interface with the given index, one per line.
            use Socket qw(:all);
            my $idx = shift;
            my ($s, $t);
            if (socket($s, AF_INET, SOCK_DGRAM, 0)
              && setsockopt($s, IPPROTO_IP, 25, pack("i", $idx)) # IP_BOUND_IF
              && connect($s, pack_sockaddr_in(53, inet_aton("1.1.1.1")))) {
              print inet_ntoa((unpack_sockaddr_in(getsockname($s)))[1]), "\n";
            }
            my (undef, $ai) = getaddrinfo("2606:4700:4700::1111", "53", { socktype => SOCK_DGRAM, flags => AI_NUMERICHOST });
            if (socket($t, AF_INET6, SOCK_DGRAM, 0)
              && setsockopt($t, IPPROTO_IPV6, 125, pack("i", $idx)) # IPV6_BOUND_IF
              && connect($t, $ai->{addr})) {
              print +(getnameinfo(getsockname($t), NI_NUMERICHOST))[1], "\n";
            }
          '';
        in
        # Same listing as on Linux; macOS has no `ip route get`, so a Perl
        # helper asks the kernel which source address each interface uses.
        # bash
        ''
          DEFAULT_IF=$(route -n get default 2>/dev/null | awk '/interface:/ {print $2}'); \
          ifconfig -a -v | awk -v def="$DEFAULT_IF" -v helper="${iplSourceAddresses}" '
            function show(   cmd, line, a, k, n, p, s, col, act) {
              if (n4 + n6 == 0) return
              delete act
              if (idx != "") {
                cmd = "/usr/bin/perl " helper " " idx
                while ((cmd | getline line) > 0) act[line] = 1
                close(cmd)
              }
              n = 0
              # Active IPv4 first, then the other IPv4, then IPv6 the same way.
              for (k = 1; k <= n4; k++) if (v4[k] in act) list[++n] = v4[k]
              for (k = 1; k <= n4; k++) if (!(v4[k] in act)) list[++n] = v4[k]
              for (k = 1; k <= n6; k++) if (v6[k] in act) list[++n] = v6[k]
              for (k = 1; k <= n6; k++) if (!(v6[k] in act)) list[++n] = v6[k]
              col = (state == "UP") ? green : (state == "UNKNOWN") ? yel : red
              s = col sprintf("%-7s", state) r
              for (k = 1; k <= n; k++) {
                a = list[k]
                p = (a in act) ? purp a r " " green "●" r : dim a r
                if (k == 1) printf "%s%-10s%s  %s  %s", cyan, iface, r, s, p
                else printf "%21s%s", "", p
                if (k == 1 && iface == def) printf "  %s← default%s", yel, r
                printf "\n"
              }
            }
            BEGIN {
              c = "\033["; r = c "0m"; cyan = c "1;36m"; green = c "1;32m"; red = c "1;31m"
              purp = c "1;35m"; yel = c "1;33m"; dim = c "2m"
            }
            /^[a-z]+[0-9]*:/ {
              show()
              # Tunnels such as utun have no status line, so their state is unknown.
              iface = substr($1, 1, length($1) - 1); idx = ""; state = "UNKNOWN"; n4 = 0; n6 = 0
              for (i = 2; i < NF; i++) if ($i == "index") idx = $(i + 1)
              next
            }
            /status: active/ { state = "UP" }
            /status: inactive/ { state = "DOWN" }
            $1 == "inet" && $2 !~ /^127\./ { v4[++n4] = $2 }
            $1 == "inet6" && $2 !~ /%/ && $2 != "::1" { v6[++n6] = $2 }
            END { show() }
          '
        ''
      else
        "echo 'Unsupported OS'";
    ips = "echo \"IPv4: $(ip4)\nIPv6: $(ip6)\n$(ipl)\"";
  };

  xdg.configFile = {
    "btop/themes/jb-light.theme".source = ./btop/jb-light.theme;
    "btop/themes/jb-dark.theme".source = ./btop/jb-dark.theme;
    "btop/light/jb.theme".source = ./btop/jb-light.theme;
    "btop/dark/jb.theme".source = ./btop/jb-dark.theme;
    "process-compose/jb-light.yaml".source = ./process-compose/jb-light-theme.yaml;
    "process-compose/jb-dark.yaml".source = ./process-compose/jb-dark-theme.yaml;
    # Home Manager protects an existing custom theme from being overwritten.
    "process-compose/theme.yaml".source =
      config.lib.file.mkOutOfStoreSymlink "${config.xdg.configHome}/process-compose/jb-active.yaml";
    "fzf/light.fzfrc".text = builtins.readFile ./fzf/light.fzfrc;
    "fzf/dark.fzfrc".text = builtins.readFile ./fzf/dark.fzfrc;
    "grep/grep-colors-light" = {
      text = "mt=01;48;5;223:fn=38;5;16:ln=38;5;244:ms=01;48;5;223:mc=01;48;5;223:sl=0:cx=0:se=0";
    };
    "grep/grep-colors-dark" = {
      text = "mt=01;38;5;16;48;5;137:fn=38;5;250:ln=38;5;243:ms=01;38;5;16;48;5;137:mc=01;38;5;16;48;5;137:sl=0:cx=0:se=0";
    };
    # leaf reads its theme only when it starts. Zsh sets LEAF_THEME to match the
    # terminal and Neovim passes --theme; this one follows the desktop.
    "leaf/config.toml".text = ''
      theme = "${if config.services.tool-theme.enable then "jb-active" else "jb-light"}"
      code-line-numbers = false
      hyper-link-prefix = ""
    '';
    "leaf/themes/jb-light.toml".source = ./leaf/jb-light.toml;
    "leaf/themes/jb-dark.toml".source = ./leaf/jb-dark.toml;
    "ripgrep/.ripgreprc-light".text = builtins.readFile ./ripgrep/ripgreprc-light;
    "ripgrep/.ripgreprc-dark".text = builtins.readFile ./ripgrep/ripgreprc-dark;
    "zsh/zsh-hist-sub-light".text = builtins.readFile ./zsh/zsh-hist-sub-light;
    "zsh/zsh-hist-sub-dark".text = builtins.readFile ./zsh/zsh-hist-sub-dark;
    "zsh/zsh-theme-light".text = builtins.readFile ./zsh/zsh-theme-light;
    "zsh/zsh-theme-dark".text = builtins.readFile ./zsh/zsh-theme-dark;
    "tmux/tmux.conf".text = builtins.readFile ./tmux/tmux.conf;
    "vim/vimrc".source = ../../modules/home-manager/tools/development/vim/vimrc;
    # Neovim config is a project in ~/Developer; a string path keeps it editable
    "nvim".source = config.lib.file.mkOutOfStoreSymlink "${homeDir}/Developer/nvim";
  };

  home.file = {
    # Allows unfree packages for user
    ".config/nixpkgs/config.nix".text = ''
      {
        allowUnfree = true;
      }
    '';
    # Synchronizes spell file between Macs for Neovim
    ".hushlogin".text = "";
  };

  home.activation = {
    processComposeTheme = lib.mkIf (!config.services.tool-theme.enable) (
      lib.hm.dag.entryAfter [ "linkGeneration" ] ''
        run ln -sf "${config.xdg.configHome}/process-compose/jb-light.yaml" "${config.xdg.configHome}/process-compose/jb-active.yaml"
      ''
    );

    # Keep btop.conf writable so btop can save the user's other settings.
    btopTheme = lib.hm.dag.entryBetween [ "toolTheme" ] [ "linkGeneration" ] (
      ''
        btopConfig="${config.xdg.configHome}/btop/btop.conf"
        if [[ -L "$btopConfig" ]]; then
          echo "Skipping symlinked $btopConfig. Set color_theme to jb in its source."
        elif ! grep -qxF 'color_theme = "jb"' "$btopConfig" 2>/dev/null; then
          if grep -qE '^[[:space:]]*color_theme[[:space:]]*=' "$btopConfig" 2>/dev/null; then
            run ${pkgs.gnused}/bin/sed -i -E 's/^[[:space:]]*color_theme[[:space:]]*=.*/color_theme = "jb"/' "$btopConfig"
          else
            printf '\ncolor_theme = "jb"\n' | run tee -a "$btopConfig" >/dev/null
          fi
        fi
      ''
      + lib.optionalString (!config.services.tool-theme.enable) ''
        run ln -sf "${config.xdg.configHome}/btop/themes/jb-light.theme" "${config.xdg.configHome}/btop/themes/jb.theme"
      ''
    );

    init = lib.hm.dag.entryAfter [ "writeBoundary" ] (
      # bash
      ''
        mkdir -p ${homeDir}/.local/bin ${homeDir}/.local/scripts
        mkdir -p ${homeDir}/.config/fzf ${homeDir}/.config/grep ${homeDir}/.config/ripgrep ${homeDir}/.config/zsh
      ''
      # services.tool-theme links these to match the appearance; elsewhere use light
      + lib.optionalString (!config.services.tool-theme.enable) ''
        ln -sf ${homeDir}/.config/fzf/light.fzfrc ${homeDir}/.config/fzf/fzfrc
        ln -sf ${homeDir}/.config/zsh/zsh-hist-sub-light ${homeDir}/.config/zsh/zsh-hist-sub-theme
        ln -sf ${homeDir}/.config/zsh/zsh-theme-light ${homeDir}/.config/zsh/zsh-theme-theme
        ln -sf ${homeDir}/.config/grep/grep-colors-light ${homeDir}/.config/grep/grep-theme
        ln -sf ${homeDir}/.config/ripgrep/.ripgreprc-light ${homeDir}/.config/ripgrep/.ripgreprc
      ''
    );
  };

  #---------------------------------------------------------------------
  # Programs
  #---------------------------------------------------------------------

  programs.bash.enable = true;

  programs.git = {
    enable = true;
    settings = {
      user = {
        name = "Nick Kadutskyi";
        email = "nick@kadutskyi.com";
      };
      alias = {
        a = "add";
        br = "branch";
        c = "commit";
        co = "checkout";
        cp = "cherry-pick";
        d = "diff";
        p = "push";
        l = "log --graph --pretty=format:'%Cred%h%Creset -%C(yellow)%d%Creset %s %Cgreen(r) %C(bold blue)<%an>%Creset' --abbrev-commit --date=relative";
        pl = "pull";
        pr = "!f() { git fetch -fu \${2:-$(git remote |grep ^upstream || echo origin)} refs/pull/$1/head:pull/$1 && true disabled_this_for_now git checkout pr/$1; }; f";
        s = "status";
        t = "tag";
        ignore = "update-index --assume-unchanged";
        unignore = "update-index --no-assume-unchanged";
        ignored = "!git ls-files -v | grep '^[[:lower:]]'";
      };
      pull.rebase = false;
      core = {
        autocrlf = "input";
        editor = "nvim";
        excludesFile = toString (
          pkgs.writeText "gitignore_global"
            # gitignore
            ''
               # Dev environment
              .envrc.local
              .direnv/
              .devenv/
              /.env.local
              /.env.local.php
              /.env.*.local
              # macOS
              .DS_Store
              tmp
              # Neovim
              *.otter.*
              .*.swp
              .swp
              # IDE specific
              /.fleet
              /.idea
              /.nova
              /.vscode
              /.zed
            ''
        );
      };
      gpg = {
        # Sets default signature format to ssh but you can override it
        # for a single command like this: `git -c "gpg.format=openpgp" commit`
        format = "ssh";
        ssh.allowedSignersFile = "${./git/allowed_signers}";
        # Use this public key for ssh signing while gpg signing will
        # use the one based on email
        ssh.defaultKeyCommand = "echo 'key::ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUOOm/kpbXdO0Zg7XzDK3W67QUCZ/jutXK8w+pgoZqq'";
        openpgp.program = "gpg";
      };
      push = {
        followTags = true;
      };
    };
    signing = {
      key = null;
      signByDefault = true;
    };
  };
  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
  };

  programs.starship = {
    enable = true;
    settings = import ./starship/starship.nix {
      inherit
        config
        lib
        pkgs
        machine
        ;
    };
  };
  # The config above is zsh's. Bash gets its own copy with its prompt
  # character. Each shell points STARSHIP_CONFIG at its own file, because the
  # variable is inherited, e.g. by zsh started from bash.
  xdg.configFile."starship/bash.toml".source = (pkgs.formats.toml { }).generate "starship-bash.toml" (
    import ./starship/starship.nix {
      inherit
        config
        lib
        pkgs
        machine
        ;
      shell = "bash";
    }
  );
  programs.bash.initExtra = ''
    export STARSHIP_CONFIG="${config.xdg.configHome}/starship/bash.toml"
    # Per interactive shell, not in sessionVariables, which are set once and
    # inherited, so every later shell and process would get the first one's
    # terminal.
    GPG_TTY=$(tty)
    export GPG_TTY
  '';

  programs.zsh = {
    enable = true;
    dotDir = "${config.xdg.configHome}/zsh";
    # Explicit, since zsh picks vi mode itself when $EDITOR contains "vi"
    # (nvim). nix-darwin's /etc/zshrc already runs `bindkey -e`; NixOS's doesn't.
    defaultKeymap = "emacs";
    enableCompletion = true;
    autosuggestion = {
      enable = true;
    };
    syntaxHighlighting = {
      enable = true;
      # Home Manager adds "main" itself; brackets runs after it.
      highlighters = lib.mkAfter [ "brackets" ];
    };
    plugins = [
      {
        name = "zsh-completions";
        src = pkgs.zsh-completions;
      }
      {
        name = "zsh-history-substring-search";
        src = pkgs.zsh-history-substring-search;
        file = "share/zsh-history-substring-search/zsh-history-substring-search.zsh";
      }
      # Adds SSH connection info to tab title if connected to my computers
      {
        name = "zsh-tab-title";
        src = pkgs.fetchFromGitHub {
          owner = "trystan2k";
          repo = "zsh-tab-title";
          rev = "5e56b9e2d4fdb042b979fee75de6bfa4aa80a8a1";
          sha256 = "sha256-EbgHIH1EeaoES+w14kVynomUrmyOahFnxMgzrI1mOig=";
        };
      }
    ];
    history = {
      save = 1000000000;
      size = 1000000000;
      ignoreAllDups = false;
      path = "${config.xdg.dataHome}/zsh/zsh_history";
    };
    initContent =
      # bash
      ''
        ${builtins.readFile ./zsh/zshrc}
        ${builtins.readFile ./zsh/terminal-theme.zsh}
        export STARSHIP_CONFIG="${config.programs.starship.configPath}"
        # See bash's initExtra above; zsh's $TTY saves running tty.
        export GPG_TTY=$TTY
      '';
  };
}
