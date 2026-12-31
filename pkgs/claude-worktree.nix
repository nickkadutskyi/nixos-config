{ pkgs }:
# Makes and removes worktrees for coding agents. Claude Code runs it as its
# WorktreeCreate and WorktreeRemove hooks, and OpenCode through the plugin in
# modules/home-manager/tools/development/opencode/plugins/worktree.ts. Both pass
# JSON on stdin. So `claude --worktree`, isolated subagents and OpenCode's
# worktrees all use a jj workspace in jj repos. In other repos this makes the
# git worktree that Claude Code would have made without the hooks.
#
#   create   {"name", "base"?}            prints the worktree's directory
#   remove   {"worktree_path", "force"?}  exits with 3 if "force" is false and
#                                         removing it would lose edits
#   list     {}                           prints the main checkout's directory,
#                                         then each worktree's
#
# Workspaces are colocated: they get a .git too, so git works in them. Claude
# Code refuses one without it, because git would find the main checkout's .git.
pkgs.writeShellApplication {
  name = "claude-worktree";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.git
    pkgs.gnugrep
    pkgs.jq
    pkgs.jujutsu
  ];
  text = ''
    input=$(cat)

    case "''${1:-}" in
      create)
        name=$(jq -r .name <<< "$input" | tr / +)
        rev=$(jq -r '.base // empty' <<< "$input")
        if root=$(jj workspace root --name default 2> /dev/null || jj root 2> /dev/null); then
          dir="$root/.claude/worktrees/$name"
          # An existing one is reused, so `claude --worktree <name>` returns to it.
          if [[ ! -e "$dir/.jj" ]]; then
            mkdir -p "''${dir%/*}"
            # Without -r it starts from the closest immutable ancestor of @, so
            # it shares no commits with @ that either side could still rewrite.
            # In a repo that was never pushed that is the empty root commit, so
            # it starts from the last commit there.
            base=()
            if [[ -n "$rev" ]]; then
              base=(-r "$rev")
            elif [[ -z $(jj -R "$root" log --no-graph -r 'heads(::@ & immutable()) ~ root()' -T commit_id) ]]; then
              base=(-r @-)
            fi
            jj -R "$root" workspace add --colocate --name "$name" "''${base[@]}" "$dir" >&2
          elif [[ -n "$rev" ]]; then
            echo "$dir already exists, so it can't start from $rev" >&2
            exit 1
          fi
        else
          root=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
          dir="$root/.claude/worktrees/$name"
          if [[ ! -e "$dir/.git" ]]; then
            if [[ -z "$rev" ]]; then
              rev=origin/HEAD
              # A repo without a remote has no origin/HEAD.
              git -C "$root" rev-parse --quiet --verify "$rev^{commit}" > /dev/null || rev=HEAD
            fi
            git -C "$root" worktree add -b "worktree-$name" "$dir" "$rev" >&2
          elif [[ -n "$rev" ]]; then
            echo "$dir already exists, so it can't start from $rev" >&2
            exit 1
          fi
        fi
        # Claude Code takes the path from stdout, so all else goes to stderr.
        echo "$dir"
        ;;
      remove)
        dir=$(jq -r .worktree_path <<< "$input")
        force=$(jq -r 'if .force == false then "" else "1" end' <<< "$input")
        [[ -d "$dir" ]] || exit 0
        cd "$dir/../../.."
        # .jj/repo is a file in an added workspace, a directory in the main one.
        if [[ -f "$dir/.jj/repo" ]]; then
          # Snapshots the last edits, so they stay in the repo as a commit.
          status=$(jj -R "$dir" --color never status 2>&1)
          echo "$status" >&2
          # Files over snapshot.max-new-file-size are only in the directory.
          if [[ -z "$force" ]] && grep -q 'Refused to snapshot' <<< "$status"; then
            exit 3
          fi
          jj -R "$dir" workspace forget >&2
          rm -rf -- "$dir"
        else
          if [[ -z "$force" && -n $(git -C "$dir" status --porcelain) ]]; then
            echo "$dir has uncommitted changes" >&2
            exit 3
          fi
          git worktree remove --force "$dir" >&2
          # -d keeps a branch that has unmerged commits.
          git branch -d "worktree-''${dir##*/}" >&2 || true
        fi
        ;;
      list)
        root=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
        echo "$root"
        for dir in "$root"/.claude/worktrees/*; do
          if [[ -e "$dir/.git" ]]; then
            echo "$dir"
          fi
        done
        ;;
      *)
        echo "usage: claude-worktree create|remove|list" >&2
        exit 2
        ;;
    esac
  '';
}
