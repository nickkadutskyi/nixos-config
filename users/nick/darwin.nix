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
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  homeDir = config.home.homeDirectory;
  # Empties package manager caches; anything still needed is downloaded again.
  cleanPackageCaches = pkgs.writeShellApplication {
    name = "clean-package-caches";
    runtimeInputs = [ pkgs.nodejs ];
    text = ''
      status=0
      run() {
        echo "== $(date) $*"
        "$@" || status=1
      }

      if [ -x /opt/homebrew/bin/brew ]; then
        run env HOMEBREW_NO_AUTO_UPDATE=1 /opt/homebrew/bin/brew cleanup -s --prune=all
      fi
      run npm cache verify
      # Each pnpm major only prunes its own store version (v10, v11). Outside a
      # shell pnpm doesn't see XDG_DATA_HOME, so name the store.
      store="${config.xdg.dataHome}/pnpm/store"
      if [ -d "$store/v10" ]; then
        run ${lib.getExe pkgs.pnpm_10} store prune --store-dir "$store"
      fi
      if [ -d "$store/v11" ]; then
        run ${lib.getExe pkgs.pnpm_11} store prune --store-dir "$store"
      fi
      exit "$status"
    '';
  };
  syncHomeDir = homeDir + "/Library/Mobile\ Documents/com\~apple\~CloudDocs/Sync/HOME";
  cfgSync = syncHomeDir + "/.config";
  # btop can't tell efficiency (E) cores from performance (P) ones on a Mac, so
  # the CPU name above its core list says which are which.
  btopCpuNames = {
    Nicks-Mac-mini-0 = "M2 Pro C0-3=E C4-9=P";
    Nicks-MacBook-Air-0 = "M2 C0-3=E C4-7=P";
  };
in
{
  #---------------------------------------------------------------------
  # Services and Modules
  #---------------------------------------------------------------------
  imports = [
    ./rex
  ];

  # Tool Theme Switching
  services.tool-theme.enable = true;
  # Snippety Helper
  services.snippety-helper = {
    enable = true;
    commands.address = ./snippety-helper/address.sh;
  };

  # Runs daily at 12:30, or when the Mac next wakes.
  launchd.agents.clean-package-caches = {
    enable = true;
    config = {
      ProgramArguments = [ (lib.getExe cleanPackageCaches) ];
      StartCalendarInterval = [
        {
          Hour = 12;
          Minute = 30;
        }
      ];
      ProcessType = "Background";
      LowPriorityIO = true;
      StandardOutPath = "${homeDir}/Library/Logs/clean-package-caches.log";
      StandardErrorPath = "${homeDir}/Library/Logs/clean-package-caches.log";
    };
  };

  #---------------------------------------------------------------------
  # Packages
  #---------------------------------------------------------------------
  home.packages = [
    # ----------------------------------------------------------------
    # Tooling
    # ----------------------------------------------------------------
    pkgs.blueutil # Control bluetooth
    pkgs.duti # Set default apps for doc types and URL schemes
    # GNU Make 4 as `make`, ahead of macOS's 3.81, which lacks .ONESHELL
    # (nixos-config's Makefile needs it).
    pkgs.gnumake

    # TODO: configure it
    # Provides php-debug
    # (pkgs.writeShellScriptBin "php-debug-adapter" ''
    #   exec ${pkgs.nodejs}/bin/node \
    #     ${pkgs.vscode-extensions.xdebug.php-debug}/share/vscode/extensions/xdebug.php-debug/out/phpDebug.js "$@"
    # '')
  ];

  #---------------------------------------------------------------------
  # Env vars and dotfiles
  #---------------------------------------------------------------------
  home.sessionVariables = {
    HOMEBREW_NO_ANALYTICS = "1";
  };

  home.sessionPath = [
    "/Applications/FlashSpace.app/Contents/Resources"
  ];

  # btop saves its own settings to btop.conf, so set only this one. After
  # btopTheme, which creates the file, and before toolTheme, which makes a
  # running btop reload it.
  home.activation.btopCpuName = lib.mkIf (btopCpuNames ? ${machine}) (
    lib.hm.dag.entryBetween [ "toolTheme" ] [ "btopTheme" ] /* bash */ ''
      btopConfig="${config.xdg.configHome}/btop/btop.conf"
      btopCpuName='custom_cpu_name = "${btopCpuNames.${machine}}"'
      if [[ -f "$btopConfig" && ! -L "$btopConfig" ]] && ! grep -qxF "$btopCpuName" "$btopConfig"; then
        if grep -qE '^[[:space:]]*custom_cpu_name[[:space:]]*=' "$btopConfig"; then
          run ${pkgs.gnused}/bin/sed -i -E "s/^[[:space:]]*custom_cpu_name[[:space:]]*=.*/$btopCpuName/" "$btopConfig"
        else
          printf '\n%s\n' "$btopCpuName" | run tee -a "$btopConfig" >/dev/null
        fi
      fi
    ''
  );

  # Karabiner refuses to use a read-only symlinked karabiner.json ("cannot be saved safely"),
  # so copy it as a regular writable file instead. A differing file is backed up first.
  home.activation.karabinerConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] /* bash */ ''
    karabinerSrc=${./karabiner/karabiner.json}
    karabinerDst="${config.xdg.configHome}/karabiner/karabiner.json"
    if [ -L "$karabinerDst" ] || ! cmp -s "$karabinerSrc" "$karabinerDst"; then
      run mkdir -p "$(dirname "$karabinerDst")"
      if [ -f "$karabinerDst" ] && [ ! -L "$karabinerDst" ]; then
        run cp "$karabinerDst" "$karabinerDst.hm-bak"
      fi
      run rm -f "$karabinerDst"
      run install -m 644 "$karabinerSrc" "$karabinerDst"
    fi
  '';

  # Activation runs brew without XDG_CONFIG_HOME, so its tap trust lands in
  # ~/.homebrew/trust.json, while the shell reads $XDG_CONFIG_HOME/homebrew.
  # Link them directly: brew won't write through a symlink into /nix/store.
  home.activation.homebrewTrust = lib.hm.dag.entryAfter [ "writeBoundary" ] /* bash */ ''
    trustDst="${config.xdg.configHome}/homebrew/trust.json"
    trustSrc="${homeDir}/.homebrew/trust.json"
    if [ "$(readlink "$trustDst")" != "$trustSrc" ]; then
      run mkdir -p -m 700 "$(dirname "$trustDst")"
      if [ -f "$trustDst" ] && [ ! -L "$trustDst" ]; then
        run mv "$trustDst" "$trustDst.hm-bak"
      fi
      run ln -sfn "$trustSrc" "$trustDst"
    fi
  '';

  xdg.configFile = {
    "flashspace/profiles.json".source = config.lib.file.mkOutOfStoreSymlink (cfgSync + "/flashspace/profiles.json");
    "flashspace/settings.json".source = config.lib.file.mkOutOfStoreSymlink (cfgSync + "/flashspace/settings.json");
    "nvim_spell".source = config.lib.file.mkOutOfStoreSymlink (cfgSync + "/nvim_spell");
  };

  home.file = {
    # Adds custom BibTeX types and fields to BibDesk
    "Library/Application\ Support/BibDesk/TypeInfo.plist".source = ./bibdesk/TypeInfo.plist;
    # Adds my custom templates to BibDesk
    "Library/Application\ Support/BibDesk/Templates/mdApaTemplate.txt".source = ./bibdesk/Templates/mdApaTemplate.txt;
    # Matches TablePro to the jb colors in Neovim and the terminal
    "Library/Application Support/TablePro/Themes/jb-light.json".source = ./tablepro/jb-light.json;
    "Library/Application Support/TablePro/Themes/jb-dark.json".source = ./tablepro/jb-dark.json;
    ".local/scripts".source = config.lib.file.mkOutOfStoreSymlink (syncHomeDir + "/scripts");
    ".local/bin/rex".source =
      config.lib.file.mkOutOfStoreSymlink "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex";
  };

  #---------------------------------------------------------------------
  # Programs
  #---------------------------------------------------------------------
  programs.git = {
    settings = {
      gpg = {
        # On macOS 1Password is used for signing using ssh key; rex-ssh-agent's
        # signer replaces it where it receives forwarded agents
        ssh.program = lib.mkIf isDarwin (lib.mkDefault "/Applications/1Password.app/Contents/MacOS/op-ssh-sign");
      };
    };
  };

  programs.zsh = {
    initContent =
      # bash
      ''
        # 1Password plugins initialization
        if [ -f ~/.config/op/plugins.sh ]; then
          # shellcheck disable=SC1090
          source ~/.config/op/plugins.sh
        fi
      '';
  };

  #---------------------------------------------------------------------
  # System and UI
  #---------------------------------------------------------------------
  targets.darwin.currentHostDefaults = lib.mkIf isDarwin {
    "com.apple.controlcenter" = {
      FocusModes = 2;
    };
  };
  targets.darwin.defaults = lib.mkIf isDarwin {
    "com.apple.driver.AppleBluetoothMultitouch.mouse" = {
      MouseButtonDivision = 55;
      MouseButtonMode = "TwoButton";
      MouseHorizontalScroll = 1;
      MouseMomentumScroll = 1;
      MouseOneFingerDoubleTapGesture = 1;
      MouseTwoFingerDoubleTapGesture = 3;
      MouseTwoFingerHorizSwipeGesture = 2;
      MouseVerticalScroll = 1;
      UserPreferences = 1;
    };
    # Dock configurations
    "com.apple.dock" = {
      autohide = true;
      "mru-spaces" = false;
      # Persistent Dock items on the left (using for frequently used apps)
      "persistent-apps" = [
        {
          "tile-data"."file-data" = {
            "_CFURLString" = "file:///System/Applications/Calendar.app/";
            "_CFURLStringType" = 15;
          };
          "tile-type" = "file-tile";
        }
        {
          "tile-data"."file-data" = {
            "_CFURLString" = "file:///System/Applications/Mail.app/";
            "_CFURLStringType" = 15;
          };
          "tile-type" = "file-tile";
        }
        {
          "tile-data"."file-data" = {
            "_CFURLString" = "file:///Applications/Telegram.app/";
            "_CFURLStringType" = 15;
          };
          "tile-type" = "file-tile";
        }
        {
          "tile-data"."file-data" = {
            "_CFURLString" = "file:///System/Applications/Messages.app/";
            "_CFURLStringType" = 15;
          };
          "tile-type" = "file-tile";
        }
        {
          "tile-data"."file-data" = {
            "_CFURLString" = "file:///System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app/";
            "_CFURLStringType" = 15;
          };
          "tile-type" = "file-tile";
        }
        {
          "tile-data"."file-data" = {
            "_CFURLString" = "file:///Applications/Rex.app/";
            "_CFURLStringType" = 15;
          };
          "tile-type" = "file-tile";
        }
      ];
      # Persistent Dock items on the right (using for quick access folders)
      # arrangement: 1 name, 2 date added, 3 date modified, 4 date created, 5 kind
      # displayas: 0 stack, 1 folder; showas: 0 automatic, 1 fan, 2 grid, 3 list
      "persistent-others" = [
        {
          "tile-data" = {
            "file-data" = {
              "_CFURLString" = "file:///Users/nick/Desktop/";
              "_CFURLStringType" = 15;
            };
            arrangement = 1;
            displayas = 0;
            showas = 0;
          };
          "tile-type" = "directory-tile";
        }
        {
          "tile-data" = {
            "file-data" = {
              "_CFURLString" = "file:///Users/nick/Downloads/";
              "_CFURLStringType" = 15;
            };
            arrangement = 2;
            displayas = 0;
            showas = 1;
          };
          "tile-type" = "directory-tile";
        }
        {
          "tile-data" = {
            "file-data" = {
              "_CFURLString" = "file:///Users/nick/Library/Mobile%20Documents/com~apple~CloudDocs/Screenshots/";
              "_CFURLStringType" = 15;
            };
            arrangement = 4;
            displayas = 0;
            showas = 1;
          };
          "tile-type" = "directory-tile";
        }
      ];
    };

    NSGlobalDomain = {
      _HIHideMenuBar = true;
      # Enable full keyboard access for all controls (Keyboard navigation)
      AppleKeyboardUIMode = 3;
      # Instead of special char menu repeat the character
      ApplePressAndHoldEnabled = false;
      AppleShowAllExtensions = true;
      # Appearance to auto
      AppleInterfaceStyleSwitchesAutomatically = true;
      # Languages in Regional Settings
      AppleLanguages = [
        "en-US"
        "ru-US"
        "uk-US"
      ];
      AppleLocale = "en_US";
      # "com.apple.mouse.tapBehavior" = 1;
      # Delay before starting key repeat
      InitialKeyRepeat = 15;
      # Frequency of key repeat
      KeyRepeat = 2;
      # Save to iCloud (Desktop & Documents Folders)
      NSDocumentSaveNewDocumentsToCloud = false;
      # Prefer tabs when opening documents (always|fullscreen|never)
      AppleWindowTabbingMode = "always";
      # To have consistent font rendering across all apps
      AppleFontSmoothing = 0;
      # @ = Cmd; ^ = Control; ~ = Option; $ = Shift
      NSUserKeyEquivalents = {
        "Move Tab to New Window" = "~$n";
        # "Left" = "~^←";
        # "Right" = "~^→";
        # "Up" = "~^↑";
        # "Down" = "~^↓";
        # "Center" = "~^c";
        # "Fill" = "~^m";
      };
      # Use F1, F2, etc. keys as standard function keys
      "com.apple.keyboard.fnState" = true;
    };

    "com.apple.AppleMultitouchTrackpad" = {
      Clicking = true;
      TrackpadThreeFingerDrag = true;
      # TrackpadFourFingerHorizSwipeGesture = 0;
      # TrackpadThreeFingerHorizSwipeGesture = 2;
    };
    "com.apple.driver.AppleBluetoothMultitouch.trackpad" = {
      # TrackpadFourFingerHorizSwipeGesture = 0;
      # TrackpadThreeFingerHorizSwipeGesture = 2;
    };

    # Stage Manager
    "com.apple.WindowManager" = {
      GloballyEnabled = false;
      EnableStandardClickToShowDesktop = 1;
      StandardHideDesktopIcons = 1;
      HideDesktop = 1;
      StageManagerHideWidgets = 0;
      StandardHideWidgets = 1;
      AutoHide = true;
      EnableTiledWindowMargins = 0;
    };

    # Adds Input Sources
    "com.apple.HIToolbox" = {
      AppleFnUsageType = 3;
      AppleEnabledInputSources = [
        {
          InputSourceKind = "Keyboard Layout";
          "KeyboardLayout ID" = 12825;
          "KeyboardLayout Name" = "Colemak";
        }
        {
          InputSourceKind = "Keyboard Layout";
          "KeyboardLayout ID" = 19458;
          "KeyboardLayout Name" = "RussianWin";
        }
        {
          InputSourceKind = "Keyboard Layout";
          "KeyboardLayout ID" = -2354;
          "KeyboardLayout Name" = "Ukrainian-PC";
        }
        {
          "Bundle ID" = "com.apple.CharacterPaletteIM";
          InputSourceKind = "Non Keyboard Input Method";
        }
        {
          "Bundle ID" = "com.apple.PressAndHold";
          InputSourceKind = "Non Keyboard Input Method";
        }
        {
          "Bundle ID" = "com.apple.inputmethod.ironwood";
          InputSourceKind = "Non Keyboard Input Method";
        }
        {
          InputSourceKind = "Keyboard Layout";
          "KeyboardLayout ID" = 0;
          "KeyboardLayout Name" = "U.S.";
        }
      ];
    };

    "com.apple.Safari" = {
      AlwaysRestoreSessionAtLaunch = false;
      AutoFillCreditCardData = false;
      AutoFillFromAddressBook = true;
      AutoFillMiscellaneousForms = true;
      AutoFillPasswords = true;
      AutoOpenSafeDownloads = true;
      CommandClickMakesTabs = true;
      EnableNarrowTabs = true;
      ExtensionsEnabled = true;
      FindOnPageMatchesWordStartsOnly = false;
      HomePage = "";
      IncludeDevelopMenu = true;
      # @ = Cmd; ^ = Control; ~ = Option; $ = Shift
      NSUserKeyEquivalents = {
        "Share…" = "@~s";
      };
      OpenNewTabsInFront = false;
      PreloadTopHit = true;
      SearchProviderIdentifier = "com.google.www";
      SearchProviderShortName = "Google";
      SendDoNotTrackHTTPHeader = true;
      "ShowFavoritesBar-v2" = false;
      ShowOverlayStatusBar = true;
      ShowStandaloneTabBar = false;
      SuppressSearchSuggestions = false;
      UniversalSearchEnabled = true;
      WebKitStorageBlockingPolicy = 1;
    };

    "com.apple.ActivityMonitor" = {
      # Applications in 12 hours
      ShowCategory = 109;
    };

    "com.apple.iCal" = {
      "number of hours displayed" = 6;
    };

    "com.apple.finder" = {
      ShowPathbar = true;
      ShowStatusBar = true;
      FXICloudDriveEnabled = true;
      FXICloudDriveDesktop = true;
      FXICloudDriveDocuments = true;
      # @ = Cmd; ^ = Control; ~ = Option; $ = Shift
      NSUserKeyEquivalents = {
        "Tags…" = "~$t";
      };
    };

    "com.apple.mail" = {
      # @ = Cmd; ^ = Control; ~ = Option; $ = Shift
      NSUserKeyEquivalents = {
        # disabled because conflicts with native macOS shortcuts
        # "Mail Selection to Task" = "@$r";
        "Navigate to Mailbox" = "@^n";
        "Move to Mailbox" = "@^m";
        "Get deep links for selected messages" = "@^~d";
        "Markdown to RTF" = "@^r";
        "Paste as Quotation" = "@^v";
        "Take All Accounts Offline" = "@$m";
        "Take All Accounts Online" = "@$o";
      };
      ConversationViewSortDescending = true;
      ShowBccHeader = true;
      ShowCcHeader = true;
      ShouldShowUnreadMessagesInBold = true;
      ShowComposeFormatInspectorBar = true;
      ShowPriorityControl = true;
      ShowReplyToHeader = false;
      SignaturePlacedAboveQuotedText = false;
    };

    "com.mitchellh.ghostty" = {
      # @ = Cmd; ^ = Control; ~ = Option; $ = Shift
      NSUserKeyEquivalents = {
        "New Term Tab in Home" = "@~t";
        "New Term Window in Home" = "@~n";
        "New Term Split Down in Home" = "@$~d";
      };
    };

    # "com.apple.freeform" = {
    #   # @ = Cmd; ^ = Control; ~ = Option; $ = Shift
    #   NSUserKeyEquivalents = {
    #     "Text Box" = "@$t";
    #     "Sticky Note" = "@~s";
    #     "Rectangle" = "@r";
    #     "Rounded Rectangle" = "@$r";
    #     "Oval" = "@o";
    #     "Diamond" = "@$d";
    #     "Quote Bubble" = "@b";
    #     "Line" = "@$l";
    #     "Connection Line" = "@$~l";
    #   };
    # };

    # Keyboard Shortucts
    "com.apple.symbolichotkeys" = {
      AppleSymbolicHotKeys = {
        # Enables ^ + -> and ^ + <- to switch between spaces
        "79" = {
          enabled = true;
        };
        "81" = {
          enabled = true;
        };
        # Screenshot related shortcuts
        # Save picture of screen as a file (Shift + Command + 3)
        "28" = {
          enabled = false;
        };
        # Copy picture of screen to clipboard (Shift + Command + Control + 3)
        "29" = {
          enabled = false;
        };
        # Save picture of selected area as a file (Shift + Command + 4)
        "30" = {
          enabled = false;
        };
        # Copy picture of selected area to clipboard (Shift + Command + Control + 4)
        "31" = {
          enabled = false;
        };
        # Screenshot and recording options (Shift + Command + 5)
        "184" = {
          enabled = false;
        };
        # Changes `Show Spotlight Search` shortcut to `Command + Space`
        "64" = {
          enabled = true;
          value = {
            parameters = [
              32
              49
              # 524288 # option key
              1048576 # command key
            ];
            type = "standard";
          };
        };
      };
    };
  };
}
