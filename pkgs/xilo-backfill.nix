{ pkgs, ... }:
pkgs.writeShellApplication {
  name = "xilo-backfill";
  runtimeInputs = [
    pkgs.xilo
    pkgs.coreutils
    pkgs.gawk
  ];
  text = ''
    cache="''${XILO_CACHE:-nick/nick-main}"
    state="''${XDG_STATE_HOME:-$HOME/.local/state}"
    mode="''${1:---all}"
    case "$mode" in
      --all|--incremental) ;;
      *) echo "usage: xilo-backfill [--all|--incremental]" >&2; exit 2 ;;
    esac
    state="$state/xilo-backfill"
    mkdir -p "$state"
    tmp=$(mktemp -d "$state/run.XXXXXX")
    export LC_ALL=C
    trap 'rm -rf "$tmp"' EXIT

    backfill() {
      echo "== $(uname -n) $(date)"
      nix path-info --all > "$tmp/store" || return
      awk '/^\/nix\/store\// && !/\.drv$/' "$tmp/store" | sort -u > "$tmp/current" || return
      if [[ $mode == --incremental && -f $state/previous ]]; then
        comm -13 "$state/previous" "$tmp/current" > "$tmp/paths" || return
      else
        cp "$tmp/current" "$tmp/paths" || return
      fi
      echo "$(wc -l < "$tmp/paths") paths"
      split -l 64 "$tmp/paths" "$tmp/batch-" || return

      local batch attempt failed=0
      shopt -s nullglob
      for batch in "$tmp"/batch-*; do
        echo "$(basename "$batch"): $(wc -l < "$batch") roots"
        for attempt in 1 2 3; do
          if xilo push "$cache" - < "$batch"; then
            break
          fi
          if [[ $attempt == 3 ]]; then
            echo "Batch failed after three attempts:"
            cat "$batch"
            failed=1
          else
            sleep "$((attempt * 5))"
          fi
        done
      done
      if ((failed == 0)); then
        mv "$tmp/current" "$state/previous" || return
      fi
      echo "== finished $(date), status $failed"
      return "$failed"
    }

    backfill 2>&1 | tee "$state/latest.log"
  '';
}
