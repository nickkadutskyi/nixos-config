# llama.cpp on the Windows side of a NixOS in WSL, with the options of the
# services.llama-cpp module in nixpkgs where they make sense. NixOS writes the
# config and the setup script, and says when the script has to be run on Windows.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.windows.llama-cpp;
  root = "C:\\Users\\${config.windows.user}\\llama-cpp";
  modelPath = file: "models/${cfg.model.repository}/${file}";
  toWindows = lib.replaceStrings [ "/" ] [ "\\" ];

  setup = {
    inherit (cfg) build shareOnTailnet;
    inherit (cfg.settings) port;
    archives = lib.mapAttrsToList (name: sha256: {
      inherit name sha256;
      url = "https://github.com/ggml-org/llama.cpp/releases/download/${cfg.build}/${name}";
    }) cfg.archives;
    files = lib.mapAttrsToList (file: sha256: {
      inherit sha256;
      path = toWindows (modelPath file);
      url = "https://huggingface.co/${cfg.model.repository}/resolve/${cfg.model.revision}/${file}";
    }) cfg.model.files;
    # As in nixpkgs: ctx-size = 32768 becomes --ctx-size 32768, true a flag.
    arguments = toString (
      lib.cli.toCommandLine
        (name: {
          option = if builtins.stringLength name > 1 then "--${name}" else "-${name}";
          sep = " ";
          explicitBool = false;
          formatArg =
            value:
            let
              text = lib.generators.mkValueStringDefault { } value;
            in
            if lib.hasInfix " " text then "\"${text}\"" else text;
        })
        (
          {
            model = "${root}\\${toWindows (modelPath cfg.model.main)}";
            log-file = "${root}\\server.log";
          }
          // cfg.settings
        )
    );
  };
  # Tells whether the script last ran with this config and in this version.
  id = builtins.hashString "sha256" (builtins.toJSON setup + builtins.readFile ./llama-cpp-setup.ps1);
in
{
  options.windows.llama-cpp = {
    enable = lib.mkEnableOption "the llama.cpp HTTP server on Windows";

    build = lib.mkOption {
      type = lib.types.str;
      example = "b13813";
      description = "llama.cpp release to install.";
    };

    archives = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      description = "Files of that release to unpack together, with their SHA-256.";
    };

    model = {
      repository = lib.mkOption {
        type = lib.types.str;
        example = "unsloth/Qwen4-35B-A3B-GGUF";
        description = "Hugging Face repository to download the model from.";
      };
      revision = lib.mkOption {
        type = lib.types.str;
        description = "Commit of that repository.";
      };
      files = lib.mkOption {
        type = lib.types.attrsOf lib.types.str;
        description = "Files to download, with their SHA-256.";
      };
      main = lib.mkOption {
        type = lib.types.str;
        description = "The one of these files to load. It finds its other parts itself.";
      };
    };

    settings = lib.mkOption {
      type = lib.types.submodule {
        freeformType = lib.types.attrs;
        options = {
          host = lib.mkOption {
            type = lib.types.str;
            default = "127.0.0.1";
            description = "IP address the server listens on.";
          };
          port = lib.mkOption {
            type = lib.types.port;
            default = 8080;
            description = "Port the server listens on.";
          };
        };
      };
      default = { };
      example = {
        ctx-size = 32768;
        spec-type = "draft-mtp";
      };
      description = ''
        Command-line arguments for `llama-server`, see
        <https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md>.
      '';
    };

    shareOnTailnet = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether Tailscale on Windows passes requests from the tailnet to the
        server, at the same port. The server itself can stay on 127.0.0.1.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    windows.homeFiles = {
      "llama-cpp/setup.ps1" = ./llama-cpp-setup.ps1;
      "llama-cpp/setup.json" = pkgs.writeText "llama-cpp-setup.json" (
        builtins.toJSON (setup // { inherit id; })
      );
    };

    windows.checks = ''
      have=$(tr -d '\r\n' 2>/dev/null < llama-cpp/setup-done.txt || true)
      if [ "$have" != ${id} ]; then
        if [ -z "$have" ]; then
          echo "windows: llama.cpp isn't set up on Windows yet."
        else
          echo "windows: the llama.cpp settings have changed since its setup last ran on Windows."
        fi
        echo "Run this on Windows, in PowerShell as administrator:"
        printf '%s\n' '  powershell -ExecutionPolicy Bypass -File ${root}\setup.ps1'
      elif [ "''${NIXOS_ACTION-}" = switch ] \
        && ! curl -fsS -m 5 -o /dev/null http://127.0.0.1:${toString cfg.settings.port}/health; then
        printf '%s\n' 'windows: llama.cpp is set up but not running. See ${root}\server.log'
      fi
    '';
  };
}
