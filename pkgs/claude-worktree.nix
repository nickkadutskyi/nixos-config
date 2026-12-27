{ pkgs }:
# Claude Code's WorktreeCreate and WorktreeRemove hooks, run as `claude-worktree
# create` and `claude-worktree remove` with the hook's JSON on stdin. They make
# `claude --worktree` and isolated subagents use a jj workspace in jj repos.
# The hooks replace Claude Code's own worktree handling everywhere, so in other
# repos this makes the git worktree that Claude Code would have made.
#
# Workspaces are colocated: they get a .git too, so git works in them. Claude
# Code refuses one without it, because git would find the main checkout's .git.
pkgs.writeShellApplication {
  name = "claude-worktree";
  runtimeInputs = [
    pkgs.coreutils
    pkgs.git
    pkgs.jq
    pkgs.jujutsu
  ];
  text = ''
    input=$(cat)

    case "''${1:-}" in
      create)
        name=$(jq -r .name <<< "$input" | tr / +)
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
            if [[ -z $(jj -R "$root" log --no-graph -r 'heads(::@ & immutable()) ~ root()' -T commit_id) ]]; then
              base=(-r @-)
            fi
            jj -R "$root" workspace add --colocate --name "$name" "''${base[@]}" "$dir" >&2
          fi
        else
          root=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
          dir="$root/.claude/worktrees/$name"
          if [[ ! -e "$dir/.git" ]]; then
            git -C "$root" worktree add -b "worktree-$name" "$dir" origin/HEAD >&2
          fi
        fi
        # Claude Code takes the path from stdout, so all else goes to stderr.
        echo "$dir"
        ;;
      remove)
        dir=$(jq -r .worktree_path <<< "$input")
        [[ -d "$dir" ]] || exit 0
        cd "$dir/../../.."
        # .jj/repo is a file in an added workspace, a directory in the main one.
        if [[ -f "$dir/.jj/repo" ]]; then
          # Snapshots the last edits, so they stay in the repo as a commit.
          jj -R "$dir" status >&2
          jj -R "$dir" workspace forget >&2
          rm -rf -- "$dir"
        else
          git worktree remove --force "$dir" >&2
          # -d keeps a branch that has unmerged commits.
          git branch -d "worktree-''${dir##*/}" >&2 || true
        fi
        ;;
      *)
        echo "usage: claude-worktree create|remove" >&2
        exit 2
        ;;
    esac
  '';
}
