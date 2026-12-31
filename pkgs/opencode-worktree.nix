{ pkgs }:
# `claude --worktree` for OpenCode: opens its interface on a new session in a new
# worktree. OpenCode can only do that for `opencode run`, which has no interface,
# and its interface has no flag for the model either. So this makes the worktree
# and the session through OpenCode's API and then opens that session.
pkgs.writeShellApplication {
  name = "opencode-worktree";
  # opencode comes from the PATH, as the wrapped one in users/nick/personal.nix.
  runtimeInputs = [
    pkgs.coreutils
    pkgs.gnugrep
    pkgs.jq
  ];
  text = ''
    usage() {
      cat <<USAGE
    usage: opencode-worktree <name> [--model <provider/model>] [--base <revision>] [<prompt>]
           opencode-worktree --wait <name>

    Makes the worktree .claude/worktrees/<name> of the project in the current
    directory, and opens OpenCode there. An existing worktree is reused.

      --model   the model of the session, as in \`opencode models\`
      --base    the revision to start from, instead of the last one that is
                shared with the remote
      <prompt>  sent as the first message
      --wait    don't open anything, return when the agent in that worktree
                stops working
    USAGE
    }

    fail() {
      echo "opencode-worktree: $1" >&2
      exit 1
    }

    # On an error the response says what went wrong.
    api() {
      local response
      response=$(opencode api "$@") || fail "$response"
      printf '%s' "$response"
    }

    name="" model="" base="" prompt="" wait=""
    while (($#)); do
      case "$1" in
        -h | --help)
          usage
          exit
          ;;
        --model | --base)
          (($# > 1)) || fail "$1 needs a value"
          if [[ "$1" == --model ]]; then model=$2; else base=$2; fi
          shift 2
          ;;
        --wait)
          wait=1
          shift
          ;;
        -*) fail "unknown option $1" ;;
        *)
          if [[ -z "$name" ]]; then
            name=$1
          elif [[ -z "$prompt" ]]; then
            prompt=$1
          else
            fail "more than one prompt, quote it"
          fi
          shift
          ;;
      esac
    done
    if [[ -z "$name" ]]; then
      usage >&2
      exit 2
    fi

    project=$(api GET "/api/location?$(jq -rn --arg dir "$PWD" '"location[directory]=\($dir | @uri)"')")

    if [[ -n "$wait" ]]; then
      directory=$(jq -r .project.canonical <<< "$project")/.claude/worktrees/$(tr / + <<< "$name")
      query="limit=1&parentID=null&directory=$(jq -rn --arg dir "$directory" '$dir | @uri')"
      # A worktree that was just made gets its session a moment later.
      for ((tries = 0; ; tries++)); do
        sessions=$(api GET "/api/session?$query")
        id=$(jq -r '.data[0].id // empty' <<< "$sessions")
        [[ -z "$id" ]] || break
        ((tries < 10)) || fail "no session in $directory"
        sleep 1
      done
      # OpenCode has a request that waits, but a long wait can time out. Idle
      # twice in a row, because a new session is idle until it gets its prompt.
      idle=0
      while ((idle < 2)); do
        active=$(api GET /api/session/active)
        if jq -e --arg id "$id" '.data | has($id)' <<< "$active" > /dev/null; then
          idle=0
        else
          idle=$((idle + 1))
        fi
        ((idle == 2)) || sleep 5
      done
      echo "$name stopped working"
      exit
    fi

    # OpenCode would quietly use another model.
    if [[ -n "$model" ]] && ! opencode models | grep -qxF -- "$model"; then
      fail "no model $model, see \`opencode models\`"
    fi

    worktree=$(api POST /api/worktree --data "$(
      jq --arg name "$name" --arg base "$base" '
        { projectID: .project.id, from: .project.directory, name: $name }
        + if $base == "" then {} else { branch: $base } end
      ' <<< "$project"
    )")
    directory=$(jq -er .directory <<< "$worktree")
    session=$(api POST /api/session --data "$(
      jq -n --arg title "$name" --arg directory "$directory" --arg model "$model" '
        { title: $title, location: { directory: $directory } }
        + if $model == "" then {} else
            { model: ($model | index("/") as $i | { providerID: .[:$i], id: .[$i + 1:] }) }
          end
      '
    )")

    id=$(jq -er .data.id <<< "$session")
    # The interface's own --prompt only fills in the input box of a session that
    # already exists.
    if [[ -n "$prompt" ]]; then
      api POST "/api/session/$id/prompt" --data "$(jq -n --arg text "$prompt" '{ text: $text }')" > /dev/null
    fi
    exec opencode "$directory" --session "$id"
  '';
}
