# llama.cpp on the Windows side of a NixOS in WSL. NixOS writes the config and
# the setup script, and says when the script has to be run on Windows.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.windows.llama-cpp;
  llama-cpp = import ../../../lib/llama-cpp.nix { inherit lib; };
  root = "C:\\Users\\${config.windows.user}\\llama-cpp";
  modelPath = file: "models/${cfg.model.repository}/${file}";
  toWindows = lib.replaceStrings [ "/" ] [ "\\" ];

  setup = {
    inherit (cfg) build shareOnTailnet;
    inherit (cfg.settings) port;
    # A folder of its own, so the release's files stay as they are.
    bin =
      cfg.build
      +
        lib.optionalString (cfg.patchedFiles != { })
          "-patched-${lib.substring 0 8 (builtins.hashString "sha256" (builtins.toJSON cfg.patchedFiles))}";
    patchedFiles = lib.mapAttrsToList (name: sha256: { inherit name sha256; }) cfg.patchedFiles;
    archives = lib.mapAttrsToList (name: sha256: {
      inherit name sha256;
      url = "https://github.com/ggml-org/llama.cpp/releases/download/${cfg.build}/${name}";
    }) cfg.archives;
    files = lib.mapAttrsToList (file: sha256: {
      inherit sha256;
      path = toWindows (modelPath file);
      url = llama-cpp.fileUrl cfg.model file;
    }) cfg.model.files;
    arguments = llama-cpp.toArguments (text: if lib.hasInfix " " text then "\"${text}\"" else text) (
      {
        model = "${root}\\${toWindows (modelPath cfg.model.main)}";
        log-file = "${root}\\server.log";
      }
      // cfg.settings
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

    patchedFiles = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      example = {
        "ggml-cuda.dll" = "<SHA-256>";
      };
      description = ''
        Files to use instead of the release's, with their SHA-256. For a fix
        that isn't released yet: build them from the same release and put them
        in `llama-cpp\patched` in the Windows user's home folder.
      '';
    };

    model = llama-cpp.modelOptions;

    settings = llama-cpp.settingsOption;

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
      "llama-cpp/setup.json" = pkgs.writeText "llama-cpp-setup.json" (builtins.toJSON (setup // { inherit id; }));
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
