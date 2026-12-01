{
  imports = [
    # macOS only; each asserts its platform when enabled
    ./services/tool-theme.nix
    ./services/snippety-helper.nix
    ./services/rex-ssh-agent.nix
    ./tools/development
    ./tools/tizen
    ./tools/web-development.nix
  ];
}
