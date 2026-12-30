# Files that a NixOS in WSL keeps in the Windows user's home folder. Windows
# can't follow links into the store, which it can't read before WSL runs, so
# they're copied.
{
  config,
  lib,
  pkgs,
  user,
  ...
}:

let
  cfg = config.windows;

  # C: is mounted in a mount namespace of its own, so nothing else sees it and
  # it's gone when this ends.
  windows-files = pkgs.writeShellApplication {
    name = "windows-files";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      diffutils
      util-linux
    ];
    text = ''
      if [ "''${1-}" != mounted ]; then
        exec unshare --mount "$0" mounted
      fi
      mkdir -p /run/windows-c
      mount -t drvfs C: /run/windows-c
      home=/run/windows-c/Users/${cfg.user}
      cd "$home"

      # Written next to the old file and renamed, so Windows never reads half.
      put() {
        cmp -s "$1" "$2" && return
        mkdir -p "$(dirname "$2")"
        cp --no-preserve=all "$1" "$2.new"
        mv "$2.new" "$2"
        echo "windows: updated $2 in C:/Users/${cfg.user}"
      }
      ${lib.concatStrings (
        lib.mapAttrsToList (path: source: ''
          put ${source} ${lib.escapeShellArg path}
        '') cfg.homeFiles
      )}
      ${cfg.checks}
    '';
  };
in
{
  imports = [ ./llama-cpp.nix ];

  options.windows = {
    user = lib.mkOption {
      type = lib.types.str;
      default = user;
      description = "Windows user whose home folder gets the files.";
    };

    homeFiles = lib.mkOption {
      type = lib.types.attrsOf lib.types.path;
      default = { };
      description = ''
        Files to copy to the Windows user's home folder at every start and
        switch, by their path in it. Changes made on Windows are overwritten.
      '';
    };

    checks = lib.mkOption {
      type = lib.types.lines;
      default = "";
      internal = true;
      description = "Shell commands to run in the Windows home folder after copying.";
    };
  };

  # If C: can't be reached, the files there stay as they are and NixOS starts
  # anyway.
  config = lib.mkIf (cfg.homeFiles != { }) {
    system.activationScripts.windowsFiles = lib.stringAfter [ "etc" ] ''
      ${pkgs.coreutils}/bin/timeout 30 ${lib.getExe windows-files} || echo "windows: couldn't check the files on C:" >&2
    '';
  };
}
