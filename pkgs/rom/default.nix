{ pkgs, rom }:
# rom with JetBrains colors that match the terminal, for `switch`, the
# Makefile and direct use. rom has a theme inside but no way to set it, so
# theme.patch makes it read one from the file in $ROM_THEME. This wrapper picks
# the file, unless ROM_THEME is already set:
#
# 1. By the terminal's background color (OSC 11). Over SSH that is the
#    terminal in front of you, whatever this machine's appearance is.
# 2. When the terminal doesn't tell, by the system's appearance:
#    services.tool-theme links ~/.config/rom/theme.toml to match it.
# 3. Otherwise rom keeps its own ANSI colors.
let
  light = ../../users/nick/rom/jb-light.toml;
  dark = ../../users/nick/rom/jb-dark.toml;

  patched = rom.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./theme.patch ];
  });

  stty = "${pkgs.coreutils}/bin/stty";
  ps = if pkgs.stdenv.hostPlatform.isDarwin then "/bin/ps" else "${pkgs.procps}/bin/ps";

  wrapper =
    pkgs.writeShellScript "rom"
      # bash
      ''
        # Prints the terminal's answer to OSC 11. Every terminal answers the
        # question after it (DA1), so nothing waits for long. Runs in a subshell;
        # "saved" isn't local, since the EXIT trap runs after the function.
        ask_terminal() {
          local part answer=""
          # Only the foreground job may change the terminal's settings
          [[ $(${ps} -o stat= -p $$) == *+* ]] || return
          { exec 5<>/dev/tty; } 2>/dev/null || return
          saved=$(${stty} -g <&5) || return
          # macOS sets a flag of its own (PENDIN) when it leaves raw mode, so
          # stty restores everything but complains that the result differs.
          trap '${stty} "$saved" <&5 2>/dev/null' EXIT
          trap 'exit 130' INT TERM HUP
          ${stty} -echo -icanon min 1 time 0 <&5
          printf '\e]11;?\e\\\e[c' >&5
          # The color can have a "c" in it too, so read up to the one of DA1
          while IFS= read -r -d c -t 1 part <&5; do
            answer+="''${part}c"
            [[ $answer =~ $'\e['\?[0-9\;]*c$ ]] && break
          done
          printf '%s' "$answer"
        }

        if [[ -z ''${ROM_THEME:-} && -t 2 && ''${TERM:-dumb} != dumb ]]; then
          h='([0-9a-fA-F]{2})[0-9a-fA-F]*'
          if [[ $(ask_terminal) =~ rgba?:$h/$h/$h ]]; then
            brightness=$((16#''${BASH_REMATCH[1]} * 299 + 16#''${BASH_REMATCH[2]} * 587 + 16#''${BASH_REMATCH[3]} * 114))
            if ((brightness < 128000)); then ROM_THEME=${dark}; else ROM_THEME=${light}; fi
          else
            ROM_THEME=''${XDG_CONFIG_HOME:-$HOME/.config}/rom/theme.toml
            [[ -r $ROM_THEME ]] || ROM_THEME=""
          fi
          export ROM_THEME
        fi
        exec ${patched}/bin/rom "$@"
      '';
in
pkgs.runCommand "rom-${rom.version}" { inherit (rom) version meta; } ''
  # A broken theme would stop rom, and `switch` with it: fail here instead.
  # Not in the package above, so a new color doesn't compile rom again.
  for theme in ${light} ${dark}; do
    ROM_THEME=$theme ${patched}/bin/rom --json </dev/null
  done
  install -D ${wrapper} $out/bin/rom
''
