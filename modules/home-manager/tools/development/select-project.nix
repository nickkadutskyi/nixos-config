{ pkgs, config, ... }:
let
  confDir = config.xdg.configHome;
  inherit (pkgs) list-projects;
in
pkgs.writeShellScriptBin "select-project"
  # bash
  ''
    FZF=${pkgs.fzf}/bin/fzf
    # XARGS=${pkgs.findutils}/bin/xargs
    SED=${pkgs.gnused}/bin/sed
    GIT=${pkgs.git}/bin/git
    STARSHIP=${config.programs.starship.package}/bin/starship

    # Parse arguments
    FETCH_REMOTES=false
    SHOW_GIT_INFO=false
    QUERY=""
    while [[ $# -gt 0 ]]; do
      case $1 in
        -f)
          FETCH_REMOTES=true
          shift
          ;;
        -g)
          SHOW_GIT_INFO=true
          shift
          ;;
        -gf|-fg)
          SHOW_GIT_INFO=true
          FETCH_REMOTES=true
          shift
          ;;
        *)
          QUERY="$1"
          shift
          ;;
      esac
    done

    projects=$(${list-projects}/bin/list-projects)
    project_options=()
    while read -r project_path; do
      project_path="''${project_path%/}"

      # Check for VCS status (prioritize JJ over Git)
      vcs_info=""
      if [[ "$SHOW_GIT_INFO" == true ]]; then
        # First check for JJ repo
        jj_status=$([[ -d "$project_path/.jj" ]] && cd "$project_path" && STARSHIP_SHELL=sh $STARSHIP module vcs 2>/dev/null | $SED -E 's/\x1b\[[0-9;]*m//g; s/ +$//')
        if [[ $? -eq 0 && -n "$jj_status" ]]; then
          vcs_info="$jj_status "
        elif [[ -d "$project_path/.git" ]]; then
          # Fall back to Git if no JJ repo
          # Fetch latest changes from remote to get accurate ahead/behind counts (only if -f flag is used)
          if [[ "$FETCH_REMOTES" == true ]]; then
            $GIT -C "$project_path" fetch --quiet 2>/dev/null || true
          fi
          git_status=$($GIT -C "$project_path" status --porcelain=2 --branch --show-stash --untracked-files=all 2>/dev/null)
          if [[ -n "$git_status" ]]; then
            branch=""
            unpulled=""
            unmerged=""
            is_dirty=""

            while IFS= read -r line; do
              if [[ "$line" == "# branch.head "* ]]; then
                branch=$(echo "$line" | cut -d' ' -f3)
              elif [[ "$line" == "# branch.ab "* ]]; then
                ahead_behind=$(echo "$line" | cut -d' ' -f3-)
                ahead=$(echo "$ahead_behind" | sed 's/^+\([0-9]*\) -.*/\1/')
                behind=$(echo "$ahead_behind" | sed 's/^+[0-9]* -\([0-9]*\)/\1/')
                if [[ "$behind" != "0" ]]; then
                  unpulled=" 󰦸"
                fi
                if [[ "$ahead" != "0" ]]; then
                  unmerged=" 󰧆"
                fi
              elif [[ "$line" == "1 "* ]]; then
                status_code=$(echo "$line" | cut -d' ' -f2)
                index_status="''${status_code:0:1}"
                working_status="''${status_code:1:1}"
                if [[ "$index_status" != "." || "$working_status" != "." ]]; then
                  is_dirty=" 󰇂"
                fi
              fi
            done <<<"$git_status"

            if [[ -n "$branch" ]]; then
              vcs_info="$branch$unpulled$unmerged$is_dirty "
            fi
          fi
        fi
      fi

      # Show $HOME as ~ in fzf; it is expanded back after selection
      display_path="$project_path"
      if [[ "$project_path" == "$HOME"/* ]]; then
        display_path="~''${project_path#"$HOME"}"
      fi

      # A tab separates the path from the info so it can be cut off after
      # selection; --tabstop=1 renders it as a single space.
      project_options+=("$display_path"$'\t'"$vcs_info")
    done <<<"$projects"

    selected_project_path="$(printf "%s\n" "''${project_options[@]}" |
      FZF_DEFAULT_OPTS_FILE="''${FZF_DEFAULT_OPTS_FILE:-${confDir}/fzf/fzfrc}" \
        $FZF --footer=' Projects' --ghost='Search projects' \
          -1 --tabstop=1 --bind 'ctrl-p:become(echo p {})' -q "$QUERY" |
      $SED 's/\t.*$//' | $SED "s|^\(p \)\?~/|\1$HOME/|")"

    if [[ -n "$selected_project_path" ]]; then
      echo $selected_project_path
    fi
  ''
