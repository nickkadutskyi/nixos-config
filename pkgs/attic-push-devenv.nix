{ pkgs, ... }:
# Builds the devenv shell of the project in the current directory and pushes
# its whole closure to the Attic cache, including paths built before the
# post-build hook ran. Expects the devenv flake at ./flake.nix or
# ./nix/flake.nix, entered with `use flake ... --impure` like the .envrc files.
# Uses `nix` from PATH and the attic login in ~/.config/attic.
pkgs.writeShellApplication {
  name = "attic-push-devenv";
  runtimeInputs = [
    pkgs.attic-client
    pkgs.devenv-profile
  ];
  text = ''
    cache="''${ATTIC_CACHE:-nick-main}"

    profile=$(DEVENV_PROFILE_DIR="''${XDG_STATE_HOME:-$HOME/.local/state}/attic-push-devenv" devenv-profile)
    attic push "$cache" "$profile"
  '';
}
