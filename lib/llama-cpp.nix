# What the llama.cpp modules for macOS and for Windows have in common, with the
# options of the services.llama-cpp module in nixpkgs where they make sense.
{ lib }:

{
  modelOptions = {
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

  settingsOption = lib.mkOption {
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

  fileUrl = model: file: "https://huggingface.co/${model.repository}/resolve/${model.revision}/${file}";

  # As in nixpkgs: ctx-size = 32768 becomes --ctx-size 32768, true a flag.
  toArguments =
    quote: settings:
    toString (
      lib.cli.toCommandLine (name: {
        option = if builtins.stringLength name > 1 then "--${name}" else "-${name}";
        sep = " ";
        explicitBool = false;
        formatArg = value: quote (lib.generators.mkValueStringDefault { } value);
      }) settings
    );
}
