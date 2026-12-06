{
  config,
  lib,
  pkgs,
  # The shell this config is for; it picks the prompt character.
  shell ? "zsh",
  ...
}:

let
  # Each shell's own prompt character, as in its logo or default prompt.
  # Escaped for Starship's format strings, where a bare $ starts a variable.
  char =
    lib.escape [ "\\" "$" "[" "]" "(" ")" ]
      {
        zsh = "%"; # logo
        bash = "$"; # logo
        powershell = ">"; # logo
        nu = ">"; # default PROMPT_INDICATOR
        fish = ">"; # default fish_prompt
      }
      .${shell};
in
{
  add_newline = false;
  format = pkgs.lib.concatStrings (
    [
      "$sudo"
      "$jobs"
      "$username"
      "$hostname"
      "$nix_shell"
      "$directory"
    ]
    ++ (
      if config.tools.development.enable then
        [ "$vcs" ]
      else
        [
          "$git_branch"
          "$git_status"
        ]
    )
    ++ [
      "$git_state"
      "$direnv"
      "$status"
      "$shell"
      "$character"
    ]
  );
  # How long the previous command took (only if 2s or more), then the date and
  # time the prompt was drawn, at the right edge of the input line,
  # e.g. 󰔛 3s · Thu Nov 12 01:06:06 -0800.
  right_format = "$cmd_duration$time";
  time = {
    disabled = false;
    format = "[$time]($style)";
    time_format = "%a %b %-d %H:%M:%S %:z";
    style = "dimmed";
  };
  # Most modules are dimmed: the terminal's default text color, drawn fainter,
  # so it stays readable in both light and dark themes. The path is blue, user
  # and host (shown over SSH) are yellow, and root and sudo are bold red.
  username = {
    format = "[$user]($style) ";
    style_user = "yellow";
    style_root = "bold red"; # starship's default, kept explicit; matches sudo
  };
  # "at" lives here, not in username, so a local root prompt doesn't end in
  # a dangling "root at". Over SSH the username always shows before it.
  hostname = {
    format = "[at](dimmed) [$ssh_symbol$hostname]($style) ";
    ssh_symbol = "󰌘 ";
    style = "yellow";
  };
  directory = {
    # The last 2 directories in full and the ones before them as their first
    # letter, e.g. ~/D/n/u/nick/starship, so the path never loses the repo.
    truncation_length = 2;
    fish_style_pwd_dir_length = 1;
    style = "blue";
    read_only = " 󰍁"; # nf-md-lock_outline, red by default
  };
  character = {
    # success_symbol = "[❯](purple)";
    # error_symbol = "[❯](red)";
    # vimcmd_symbol = "[❮](green)";
    success_symbol = "[${char}](purple)";
    error_symbol = "[${char}](red)";
    vimcmd_symbol = "[$](green)";
  };
  git_branch = {
    format = "[$branch(:$remote_branch)]($style) ";
    style = "dimmed";
  };
  git_status = {
    # Single 󰇂 when there are any changes (the kinds render as zero-width spaces)
    format = "([󰇂$conflicted$untracked$modified$staged$renamed$deleted]($style) )";
    style = "dimmed";
    conflicted = "​";
    untracked = "​";
    modified = "​";
    staged = "​";
    renamed = "​";
    deleted = "​";
  };
  git_state = {
    format = "[\\($state( $progress_current/$progress_total)\\)]($style) ";
    style = "yellow"; # a warning, like jj's (immutable) and (hidden)
  };
  # Shows jj modules in jj repos and git modules otherwise. The jj modules share
  # a single `jj show` call; the starship package is wrapped so that call runs
  # with --ignore-working-copy (see tools/development).
  vcs = {
    order = [
      "jj"
      "git"
    ];
    jj_modules = "$jj_bookmark$jj_change$jj_status";
    git_modules = "$git_branch$git_status";
  };
  jj_bookmark = {
    format = "[$bookmark(@$remote)]($style) ";
    style = "dimmed";
  };
  # Only rendered when @ is divergent, since $change_offset is empty otherwise.
  jj_change = {
    format = "([\\(divergent/$change_offset\\)](yellow) )";
  };
  # The change's state, plus a single 󰇂 when @ has any file changes. The file
  # kinds render as zero-width spaces so only the 󰇂 shows, not counts.
  jj_status = {
    format = "($conflicted$immutable$hidden )([󰇂$added$copied$deleted$modified$renamed]($style) )";
    style = "dimmed";
    conflicted = "[\\(conflict\\)](red)";
    immutable = "[\\(immutable\\)](yellow)";
    hidden = "[\\(hidden\\)](yellow)";
    added = "​";
    copied = "​";
    deleted = "​";
    modified = "​";
    renamed = "​";
  };
  nix_shell = {
    format = "[$symbol$state]($style) ";
    style = "dimmed";
    symbol = "󱄅";
    heuristic = true;
    impure_msg = " 󰻍";
    pure_msg = " ";
  };
  direnv = {
    format = "[$loaded]($style) ";
    disabled = false;
    # An empty list always matches, bypassing Starship's directory scan.
    # Let `direnv status` detect .envrc instead (also keeps unloaded indicators).
    detect_env_vars = [ ];
    style = "dimmed";
    loaded_msg = "󰏖";
    unloaded_msg = "󱧖"; # nf-md-package_variant_closed_remove
  };
  # Background or suspended jobs: a marker for one, the count for two or more.
  jobs = {
    format = "[$symbol$number]($style) ";
    symbol = ""; # nf-oct-gear
    style = "dimmed";
  };
  # The shell's name, in the prompt character's color, for every shell but
  # zsh (the main one), e.g. "bsh $".
  shell = {
    disabled = shell == "zsh";
    format = "[$indicator]($style) ";
    style = "purple";
  };
  # The failed command's exit code, next to the red prompt character.
  status = {
    disabled = false;
    format = "[$status]($style) ";
    style = "red";
  };
  sudo = {
    disabled = false;
    format = "[$symbol]($style) ";
    symbol = "󰠠";
    style = "bold red"; # same as username's style_root
  };
  cmd_duration = {
    # nf-md-timer_outline, then a dot separating it from the time after it
    format = "[󰔛 $duration ·]($style) ";
    style = "dimmed";
  };
}
