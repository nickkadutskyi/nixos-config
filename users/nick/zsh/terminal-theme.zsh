# A Rex or SSH client may have a different appearance from this host.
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

# Only subscribe while ZLE owns the terminal. Query once on the first
# prompt, never between commands that may already be queued over SSH.
_terminal_theme_start() {
  [[ -t 2 && $TERM != dumb ]] || return 0
  print -rnu2 -- $'\e[?2031h'
  if (( ! _terminal_theme_requested && ! PENDING && ! KEYS_QUEUED_COUNT )); then
    typeset -g _terminal_theme_requested=1
    print -rnu2 -- $'\e[?996n'
  fi
}

_terminal_theme_stop() {
  [[ -t 2 && $TERM != dumb ]] && print -rnu2 -- $'\e[?2031l'
}

_terminal_theme_dark() { _terminal_theme_apply dark }
_terminal_theme_light() { _terminal_theme_apply light }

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
add-zle-hook-widget line-init _terminal_theme_start
add-zle-hook-widget line-finish _terminal_theme_stop
zle -N _terminal_theme_dark
zle -N _terminal_theme_light
bindkey $'\e[?997;1n' _terminal_theme_dark
bindkey $'\e[?997;2n' _terminal_theme_light
