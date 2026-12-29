# A Rex or SSH client may have a different appearance from this host.
_terminal_theme_apply() {
  local mode=$1 base=${XDG_CONFIG_HOME:-$HOME/.config}
  [[ ${_terminal_theme-unknown} == "$mode" ]] && return 0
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

# These programs may own the terminal through a Rex client handoff.
# preexec's third argument includes expanded aliases (e.g. vim and ghrw).
_terminal_theme_preexec() {
  local -a words=( "${(@z)3}" )
  [[ $words[-1] == '&' ]] && return 0
  while [[ $words[1] == (command|env|sudo|[A-Za-z_]*=*) ]]; do
    shift words
  done
  case ${words[1]:t} in
    nvim|vim|vi|btop|devenv|process-compose|hunk|htop|top|less|man|fzf|select-project|prd|viddy|lazygit|yazi|markdown-preview|ssh|codex|claude|opencode|fg)
      _terminal_theme_refresh=1 ;;
  esac
}

# Subscribe only while ZLE owns the terminal. Defer a pending recheck
# until a prompt with no queued input, especially over SSH.
_terminal_theme_start() {
  [[ -t 2 && $TERM != dumb ]] || return 0
  print -rnu2 -- $'\e[?2031h'
  if (( _terminal_theme_refresh && ! PENDING && ! KEYS_QUEUED_COUNT )); then
    _terminal_theme_refresh=0
    print -rnu2 -- $'\e[?996n'
  fi
}

_terminal_theme_stop() {
  [[ -t 2 && $TERM != dumb ]] && print -rnu2 -- $'\e[?2031l'
}

# fzf widgets borrow the terminal without triggering preexec or line-init.
# Call the original shell function and recheck even when the picker is cancelled.
_terminal_theme_fzf_widget() {
  _terminal_theme_stop
  {
    "$WIDGET" "$@"
  } always {
    _terminal_theme_refresh=1
    _terminal_theme_start
  }
}

for _fzf_widget in fzf-history-widget fzf-file-widget fzf-cd-widget; do
  if [[ ${widgets[$_fzf_widget]-} == user:$_fzf_widget ]]; then
    zle -N "$_fzf_widget" _terminal_theme_fzf_widget
  fi
done
unset _fzf_widget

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

# Stock process-compose has one custom file. Ctrl-T then F reloads it
# without restarting the supervisor or the processes it manages.
function pc-theme() {
  local base=${XDG_CONFIG_HOME:-$HOME/.config}/process-compose
  local mode=$1
  case $mode in
    '') if [[ $base/jb-active.yaml -ef $base/jb-dark.yaml ]]; then
          mode=light
        else
          mode=dark
        fi ;;
    light|dark) ;;
    *) print -u2 'Usage: pc-theme [light|dark]'; return 2 ;;
  esac
  command ln -sf "$base/jb-$mode.yaml" "$base/jb-active.yaml" || return
  print "JetBrains $mode — press Ctrl-T then Shift-F in process-compose to reload."
}

# process-compose reads its theme from settings.yaml. It writes that file too,
# e.g. when another theme is picked, so set the theme again before each start.
_pc_use_custom_theme() {
  local file=${XDG_CONFIG_HOME:-$HOME/.config}/process-compose/settings.yaml
  local -a lines
  [[ -r $file ]] && lines=( "${(@f)$(<"$file")}" )
  (( ${lines[(I)theme: Custom Style]} )) && return 0
  lines=( 'theme: Custom Style' "${(@)lines:#(theme:*|)}" )
  print -rl -- "${lines[@]}" >| "$file"
}

# Don't pass --theme to process-compose: devenv may put `--` before the
# arguments, and then process-compose takes them for process names.
function devenv() {
  if [[ $1 != up || -z ${commands[devenv-flake-up]} || -n $PROC_COMP_CONFIG ||
        -n ${(M)@:#--theme(|=*)} ]]; then
    command devenv "$@"
    return
  fi
  [[ -n $_terminal_theme ]] && pc-theme "$_terminal_theme" >/dev/null
  _pc_use_custom_theme
  if [[ -t 0 && -t 1 && -n ${commands[pc-follow-terminal-theme]} ]]; then
    pc-follow-terminal-theme "${XDG_CONFIG_HOME:-$HOME/.config}/process-compose" devenv "$@"
  else
    command devenv "$@"
  fi
}

_terminal_theme_apply ""
typeset -gi _terminal_theme_refresh=1
autoload -Uz add-zsh-hook add-zle-hook-widget
add-zsh-hook preexec _terminal_theme_preexec
add-zle-hook-widget line-init _terminal_theme_start
add-zle-hook-widget line-finish _terminal_theme_stop
zle -N _terminal_theme_dark
zle -N _terminal_theme_light
bindkey $'\e[?997;1n' _terminal_theme_dark
bindkey $'\e[?997;2n' _terminal_theme_light
