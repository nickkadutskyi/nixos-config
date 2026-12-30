# The llama.cpp HTTP server on macOS. It starts with the Mac, before anyone logs
# in. The model stays out of the Nix store, where it would take up its size
# twice while it's added and end up in the binary cache.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.services.llama-cpp;
  llama-cpp = import ../../../lib/llama-cpp.nix { inherit lib; };
  user = "_llama-cpp";
  home = "/var/lib/llama-cpp";

  llama-cpp-server = pkgs.writeShellApplication {
    name = "llama-cpp-server";
    runtimeInputs = with pkgs; [
      coreutils
      curl
    ];
    text = ''
      # With the revision in the path, a new one never uses the old files.
      models=${lib.escapeShellArg "${home}/models/${cfg.model.repository}/${cfg.model.revision}"}
      mkdir -p "$models"
      cd "$models"

      # launchd starts this again after a failure, and curl then continues.
      fetch() {
        [ -e "$1" ] && return
        echo "Downloading $1"
        mkdir -p "$(dirname "$1")"
        curl -fsSL -C - --retry 5 -o "$1.part" "$2"
        if ! echo "$3  $1.part" | sha256sum --check --status; then
          echo "$1 doesn't have the expected SHA-256" >&2
          rm "$1.part"
          exit 1
        fi
        mv "$1.part" "$1"
      }
      ${lib.concatStrings (
        lib.mapAttrsToList (file: sha256: ''
          fetch ${
            lib.escapeShellArgs [
              file
              (llama-cpp.fileUrl cfg.model file)
              sha256
            ]
          }
        '') cfg.model.files
      )}
      exec ${lib.getExe' cfg.package "llama-server"} ${
        llama-cpp.toArguments lib.escapeShellArg ({ model = cfg.model.main; } // cfg.settings)
      }
    '';
  };
in
{
  options.services.llama-cpp = {
    enable = lib.mkEnableOption "the llama.cpp HTTP server";

    package = lib.mkPackageOption pkgs "llama-cpp" { };

    model = llama-cpp.modelOptions;

    settings = llama-cpp.settingsOption // {
      description = llama-cpp.settingsOption.description + ''

        Paths can be relative to the model's repository.
      '';
    };

    shareOnTailnet = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether Tailscale passes requests from the tailnet to the server, at the
        same port. The server itself can stay on 127.0.0.1.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    users.users.${user} = {
      uid = lib.mkDefault 450;
      gid = config.users.groups.${user}.gid;
      inherit home;
      createHome = true;
      shell = "/usr/bin/false";
      description = "llama.cpp server";
    };
    users.groups.${user} = {
      gid = lib.mkDefault 450;
      description = "llama.cpp server";
    };
    users.knownUsers = [ user ];
    users.knownGroups = [ user ];

    launchd.daemons.llama-cpp = {
      command = lib.getExe llama-cpp-server;
      environment.HOME = home;
      serviceConfig = {
        UserName = user;
        GroupName = user;
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 30;
        StandardOutPath = "${home}/server.log";
        StandardErrorPath = "${home}/server.log";
      };
    };

    # In the foreground, Tailscale shares the port only while this runs, so
    # nothing is left behind when it's turned off here.
    launchd.daemons.llama-cpp-tailnet = lib.mkIf cfg.shareOnTailnet {
      command = "${lib.getExe config.services.tailscale.package} serve --yes --http=${toString cfg.settings.port} http://127.0.0.1:${toString cfg.settings.port}";
      serviceConfig = {
        RunAtLoad = true;
        KeepAlive = true;
        ThrottleInterval = 30;
        StandardErrorPath = "/var/log/llama-cpp-tailnet.log";
      };
    };
  };
}
