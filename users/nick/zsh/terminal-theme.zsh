# A Rex or SSH client may have a different appearance from this host.
# Query at each prompt. Let ZLE dispatch the reply so a silent terminal
# never delays the prompt or consumes a user's first keystroke.
_terminal_theme_apply() {
  local mode=$1 base=${XDG_CONFIG_HOME:-$HOME/.config}
  typeset -g _terminal_theme=$mode
  if [[ -n $mode ]]; then
    export FZF_DEFAULT_OPTS_FILE=$base/fzf/$mode.fzfrc
    export RIPGREP_CONFIG_PATH=$base/ripgrep/.ripgreprc-$mode
    _grep_theme=$base/grep/grep-colors-$mode
    _history_theme=$base/zsh/zsh-hist-sub-$mode
    _completion_theme=$base/zsh/zsh-theme-$mode
  else
    export FZF_DEFAULT_OPTS_FILE=$base/fzf/fzfrc
    export RIPGREP_CONFIG_PATH=$base/ripgrep/.ripgreprc
    _grep_theme=$base/grep/grep-theme
    _history_theme=$base/zsh/zsh-hist-sub-theme
    _completion_theme=$base/zsh/zsh-theme-theme
  fi
  [[ -r $_grep_theme ]] && export GREP_COLORS="$(<"$_grep_theme")"
  [[ -r $_history_theme ]] && export HISTORY_SUBSTRING_SEARCH_HIGHLIGHT_FOUND="$(<"$_history_theme")"
  [[ -r $_completion_theme ]] && source "$_completion_theme"
}

_terminal_theme_query() {
  _terminal_theme_apply ""
  [[ -t 2 && $TERM != dumb ]] && print -rnu2 -- $'\e]11;?\a'
}

_terminal_theme_reply() {
  emulate -L zsh
  local ch rgb mode
  # Only read the bounded color payload after ZLE matched the OSC prefix.
  while true; do
    read -rk 1 -t 0.1 ch || return
    case $ch in
      $'\a') break ;;
      $'\e') read -rk 1 -t 0.1 ch && [[ $ch == \\ ]] || return; break ;;
      [[:xdigit:]/]) (( ${#rgb} < 19 )) || return; rgb+=$ch ;;
      *) return ;;
    esac
  done
  [[ $rgb =~ '^([[:xdigit:]]{1,4})/([[:xdigit:]]{1,4})/([[:xdigit:]]{1,4})(/[[:xdigit:]]{1,4})?$' ]] || return
  local r=$match[1] g=$match[2] b=$match[3]
  if (( 0.299 * 16#$r / (16**${#r}-1) + 0.587 * 16#$g / (16**${#g}-1) + 0.114 * 16#$b / (16**${#b}-1) < 0.5 )); then
    mode=dark
  else
    mode=light
  fi
  _terminal_theme_apply "$mode"
}

# btop gives a custom theme directory priority over its normal jb.theme.
# Keep the host link for matching clients so live OS switches still work.
function btop() {
  local base=${XDG_CONFIG_HOME:-$HOME/.config}/btop
  local mode=$_terminal_theme
  if [[ -n $mode && ! $base/themes/jb.theme -ef $base/$mode/jb.theme ]]; then
    command btop --themes-dir "$base/$mode" "$@"
  else
    command btop "$@"
  fi
}

_terminal_theme_apply ""
autoload -Uz add-zle-hook-widget
add-zle-hook-widget line-init _terminal_theme_query
zle -N _terminal_theme_reply
bindkey $'\e]11;rgb:' _terminal_theme_reply
bindkey $'\e]11;rgba:' _terminal_theme_reply
