{
  config,
  lib,
  pkgs,
  ...
}:
with lib;
let
  cfg = config.services.snippety-helper;
  homeDir = config.home.homeDirectory;
  # The App Store build of Snippety is sandboxed and can only reach
  # ~/Downloads, so it talks to the helper through files there. Snippety
  # runs bin/runner.sh itself, inside its sandbox.
  helperDir = "${homeDir}/Downloads/.snippety-helper";
  inputFile = "${helperDir}/data/input";
  outputFile = "${helperDir}/data/output";
  logDir = "${homeDir}/.local/state/snippety";
  label = "org.nix-community.home.snippety-helper";
  commandTimeout = 60;

  # Downloads folder access is granted to this path. It stays the same across
  # rebuilds, and activation only rewrites it when the compiled bytes change.
  # Anyone running as nick can replace the file, but macOS ties the grant to
  # the binary's code hash, so a replaced binary loses it.
  binaryPath = "${homeDir}/.local/libexec/snippety-helper";

  # One file per allowed command, named by the name a snippet sends.
  commandsDir = pkgs.linkFarm "snippety-helper-commands" (
    mapAttrsToList (name: path: { inherit name path; }) cfg.commands
  );

  # The loop the binary runs. It lives in the Nix store and is reached
  # through the root-owned user profile, so nick can't change what runs
  # with the binary's access. It runs only the commands in commandsDir and
  # never runs the input file's contents as code.
  loopPackage = pkgs.writeTextFile {
    name = "snippety-helper-loop";
    destination = "/bin/snippety-helper-loop";
    executable = true;
    text =
      # bash
      ''
        #!/bin/bash
        set -u
        export TMPDIR=$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)
        echo "Snippety Helper is running; commands: $(ls ${commandsDir} | tr '\n' ' ')"
        ${pkgs.fswatch}/bin/fswatch -o ${inputFile} | while read -r _; do
          name=$(head -c 64 ${inputFile} | tr -d '[:space:]')
          if [[ $name =~ ^[A-Za-z0-9_-]+$ && -x ${commandsDir}/$name ]]; then
            result=$(${pkgs.coreutils}/bin/timeout ${toString commandTimeout} ${commandsDir}/"$name" </dev/null)
            [ $? -eq 124 ] && result="#TIMEOUT#"
          else
            result="#UNKNOWN COMMAND: $name#"
          fi
          echo "$(date '+%F %T') $name"
          printf '%s\n' "$result" >${outputFile}.tmp && mv -f ${outputFile}.tmp ${outputFile}
        done
      '';
  };
  loopPath = "${config.home.profileDirectory}/bin/snippety-helper-loop";

  binary = pkgs.runCommandCC "snippety-helper" { } ''
    mkdir -p $out/bin
    $CC -O2 -Wall -Werror \
      -DLOOP='"${loopPath}"' -DHOME='"${homeDir}"' \
      -o $out/bin/snippety-helper ${./snippety-helper.c}
  '';

  # Snippety's `snippety-helper "<name>"` placeholder runs this with the
  # command name as $1 and inserts what it prints.
  runnerScript = pkgs.writeScript "snippety-helper-runner" /* bash */ ''
    #!/bin/bash
    TIMEOUT=''${2:-${toString commandTimeout}}
    let numberOfIterations=TIMEOUT*5
    rm "${outputFile}" 2>/dev/null
    printf '%s\n' "$1" > "${inputFile}"

    counter=1
    while [ ! -f "${outputFile}" ]; do
      sleep 0.20
      ((counter++))

      if [ $counter -gt $numberOfIterations ]; then
        echo "#TIMEOUT#"
        exit 0
      fi
    done

    output=$(cat "${outputFile}")
    if [ -z "$output" ]; then
        echo "#NO OUTPUT#"
    else
        echo -n "$output"
    fi
  '';
in
{
  options.services.snippety-helper = {
    enable = mkEnableOption "Snippety Helper service for macOS";

    commands = mkOption {
      type = types.attrsOf types.path;
      default = { };
      example = literalExpression ''{ address = ./address.sh; }'';
      description = ''
        Executables Snippety may run outside its sandbox, by name. A snippet
        runs one with `snippety-helper "<name>"`. They run with the helper's
        Downloads folder access and without arguments, so only list scripts
        kept in the Nix store.
      '';
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      (lib.hm.assertions.assertPlatform "services.snippety-helper" pkgs lib.platforms.darwin)
      {
        assertion = hasPrefix "/etc/profiles/" config.home.profileDirectory;
        message = "services.snippety-helper needs home-manager.useUserPackages, so its loop is reached through the root-owned /etc/profiles.";
      }
      {
        assertion = all (name: builtins.match "[A-Za-z0-9_-]+" name != null) (attrNames cfg.commands);
        message = "services.snippety-helper.commands names may only contain letters, digits, '_' and '-'.";
      }
    ];

    home.packages = [ loopPackage ];

    # Install the binary before launchd starts it, set up the files Snippety
    # uses, and remove the vendor's scripts.
    home.activation.snippetyHelperInstallation =
      lib.hm.dag.entryBetween [ "setupLaunchAgents" ] [ "writeBoundary" ]
        # bash
        ''
          YELLOW='\033[0;33m'
          NC='\033[0m'
          if ! ${pkgs.diffutils}/bin/cmp -s ${binary}/bin/snippety-helper ${binaryPath}; then
            if [ -e ${binaryPath} ]; then
              echo -e "''${YELLOW}snippety-helper: the helper binary changed, so its Downloads folder grant no longer applies."
              echo -e "Allow it again when macOS asks, or under System Settings > Privacy & Security > Files & Folders.''${NC}"
            fi
            run mkdir -p ${dirOf binaryPath}
            run install -m 0555 ${binary}/bin/snippety-helper ${binaryPath}
          fi
          run mkdir -p ${helperDir}/bin ${helperDir}/data ${logDir}
          run rm -f ${helperDir}/bin/{snippety-helper.sh,processor.sh,update.sh,uninstall.sh}
          run install -m 0555 ${runnerScript} ${helperDir}/bin/runner.sh
          run touch ${inputFile}
        '';

    # Restart the loop so it picks up a changed command list, and check the
    # privacy grants. Downloads folder grants are in the user's TCC database
    # and Full Disk Access grants in the system's; either is enough.
    home.activation.snippetyHelperRestart =
      lib.hm.dag.entryAfter [ "setupLaunchAgents" ]
        # bash
        ''
          run /bin/launchctl kickstart -k gui/$(id -u)/${label} 2>/dev/null || true

          YELLOW='\033[0;33m'
          NC='\033[0m'
          SYSTEM_DB="/Library/Application Support/com.apple.TCC/TCC.db"
          USER_DB="${homeDir}/Library/Application Support/com.apple.TCC/TCC.db"
          granted() {
            ${pkgs.sqlite}/bin/sqlite3 "$1" "SELECT client FROM access
              WHERE service='$2' AND auth_value='2' AND ($3);" 2>/dev/null
          }
          if [ -r "$SYSTEM_DB" ] && [ -r "$USER_DB" ]; then
            if [ -z "$(granted "$USER_DB" kTCCServiceSystemPolicyDownloadsFolder "client='${binaryPath}'")" ] &&
              [ -z "$(granted "$SYSTEM_DB" kTCCServiceSystemPolicyAllFiles "client='${binaryPath}'")" ]; then
              echo -e "''${YELLOW}snippety-helper needs access to your Downloads folder."
              echo "Click Allow when macOS asks, or turn on Downloads Folder for snippety-helper"
              echo "under System Settings > Privacy & Security > Files & Folders."
              echo -e "Then run: launchctl kickstart -k gui/$(id -u)/${label}''${NC}"
            fi
          fi
          if [ -r "$SYSTEM_DB" ]; then
            old=$(granted "$SYSTEM_DB" kTCCServiceSystemPolicyAllFiles \
              "client IN ('/bin/bash','/bin/sh','/usr/bin/xargs') OR client LIKE '%/gtimeout'")
            if [ -n "$old" ]; then
              echo -e "''${YELLOW}snippety-helper no longer needs these Full Disk Access grants; remove them:"
              echo "$old"
              echo -e "''${NC}"
            fi
          fi
        '';

    launchd.agents.snippety-helper = {
      enable = true;
      config = {
        # launchd must start the binary itself: macOS checks privacy grants
        # for the program a launchd job starts.
        ProgramArguments = [ binaryPath ];
        StandardOutPath = "${logDir}/org.nixos.snippety-helper.stdout.log";
        StandardErrorPath = "${logDir}/org.nixos.snippety-helper.stderr.log";
        RunAtLoad = true;
        KeepAlive = true;
      };
    };
  };
}
