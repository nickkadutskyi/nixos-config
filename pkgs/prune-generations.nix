{ pkgs }:
# Deletes generations of a Nix profile that are older than DAYS days, but
# always keeps the newest KEEP and the current one, so a machine that hasn't
# switched in a while still has a few to roll back to. Only drops the
# generation links; the store paths go at the next garbage collection.
# Uses the nix-env on PATH, so the system's own Nix edits the profile.
#   prune-generations /nix/var/nix/profiles/system 7 5
pkgs.writeShellApplication {
  name = "prune-generations";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.gawk
  ];
  text = ''
    profile=$1
    days=$2
    keep=$3
    cutoff=$(date -d "$days days ago" '+%Y-%m-%d %H:%M:%S')

    # Lines look like "  291   2026-11-29 18:57:12   (current)", oldest first.
    generations=$(nix-env -p "$profile" --list-generations)
    mapfile -t old < <(
      awk -v cutoff="$cutoff" -v keep="$keep" '
        { num[NR] = $1; date[NR] = $2 " " $3; current[NR] = ($4 == "(current)") }
        END { for (i = 1; i <= NR - keep; i++) if (!current[i] && date[i] < cutoff) print num[i] }
      ' <<< "$generations"
    )
    if [ ''${#old[@]} -gt 0 ]; then
      nix-env -p "$profile" --delete-generations "''${old[@]}"
    else
      echo "nothing to prune in $profile"
    fi
  '';
}
