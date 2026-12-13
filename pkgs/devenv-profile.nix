{ pkgs, ... }:
# Build the current project's devenv shell and print the profile used to root it.
pkgs.writeShellApplication {
  name = "devenv-profile";
  runtimeInputs = [ pkgs.gnugrep ];
  text = ''
    flakedir=""
    for dir in "$PWD" "$PWD/nix"; do
      if [ -f "$dir/flake.nix" ] && grep -q devenv "$dir/flake.nix"; then
        flakedir=$dir
        break
      fi
    done
    if [ -z "$flakedir" ]; then
      echo "devenv-profile: no devenv flake.nix in $PWD or $PWD/nix" >&2
      exit 1
    fi

    state="''${DEVENV_PROFILE_DIR:-''${XDG_STATE_HOME:-$HOME/.local/state}/devenv-profiles}"
    mkdir -p "$state"
    profile="$state/$(basename "$PWD")"

    echo "==> $(basename "$PWD")" >&2
    # devenv takes DEVENV_ROOT from the directory it is evaluated in.
    nix print-dev-env --impure --profile "$profile" "path:$flakedir" >/dev/null
    printf '%s\n' "$profile"
  '';
}
