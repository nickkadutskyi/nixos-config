{
  config,
  pkgs,
  lib,

  system,
  machine,
  user,
  inputs,
  ...
}:
{
  environment.shells = [
    pkgs.bashInteractive
    pkgs.zsh
  ];
  # Packages for all users on the system
  environment.systemPackages = [
    pkgs.dnsmasq # wildcard *.test for local development
  ];
  # AI apps install system-wide through Homebrew, which updates them sooner
  # than llm-agents.nix. Their command-line tools come from llm-agents.nix in
  # users/nick/personal.nix; nixos-personal.nix installs the same apps on NixOS.
  homebrew.casks = [
    "amp-app"
    "antigravity"
    "chatgpt"
    "claude"
    # Grok Build stays here: llm-agents.nix's grok is still on 1.x.
    "grok-build"
    # Browser that also draws pages in the terminal, for markdown-preview
    "ladybird"
    # Database client; it isn't in nixpkgs.
    "tablepro"
  ];
  homebrew.brews = [
    # Sourcegraph's own tap has each release within minutes.
    "ampcode/tap/ampcode"
  ];

  # Set Git commit hash for darwin-version.
  system.configurationRevision = inputs.self.rev or inputs.self.dirtyRev or null;

  networking.dns = [
    "1.1.1.1"
    "9.9.9.9"
    "8.8.8.8"
  ];
  networking.knownNetworkServices = [
    "Ethernet"
    "Wi-Fi"
  ];
}
