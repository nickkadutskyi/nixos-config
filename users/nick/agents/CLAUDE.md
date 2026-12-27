# Worktrees are jj workspaces

In a repository with `.jj`, `claude --worktree`, EnterWorktree and subagents with `isolation: "worktree"` get a jj workspace in `.claude/worktrees/<name>`. A hook creates it. Without `.jj`, the hook creates a normal git worktree and none of this applies.

## In a workspace

- Stay in its directory, as the environment section says. Ignore the advice there about `git stash`: jj already saves your edits.
- It has both `.jj` and `.git`, so git and `gh` work there too. The jj rules above still apply.
- Its working copy is `<name>@`, and the user's own checkout is `default@`. It starts from the last commit shared with the remote, so local work in `default@` is not in it. If the task needs that work, build on it with `jj new <rev>`.

## Working next to other sessions

All workspaces share one repository, so a commit made in one can be used from the others right away, without pushing or fetching.

- See who is working on what: `jj workspace list` and `jj log -r 'working_copies()'`.
- Read another workspace's work: `jj diff -r <name>@`, `jj log -r 'trunk()..<name>@'`, `jj file show -r <name>@ <path>`. Edits show up once a jj command has run in that workspace.
- Build on it with `jj new <name>@-`, or combine several with `jj new <a>@- <b>@- -m "message"`.
- Don't rewrite commits that belong to another workspace, including `default@`, unless the user asks. Squashing, rebasing or abandoning them changes files under that session.
- If jj says the working copy is stale, another session rewrote your commits. Run `jj workspace update-stale`, then `jj log -r 'divergent()'`. If that lists a second copy of your working copy, it holds your latest edits, which are no longer in the directory. Bring them back with `jj squash -u --from <commit id> --into @`.
- `jj undo` refuses to undo another workspace's operation. Don't override that with `--allow-cross-workspace`. Undo your own with `jj op revert <operation>`.

## Subagents

- Use `isolation: "worktree"` when subagents edit files at the same time. Tell each one to finish with `jj commit -m` and report the change ID.
- Combine the results with `jj new <id> <id>`, or put them in a line with `jj rebase -r <id> -d <id>`. Conflicts don't block either one, so resolve them at the end.
- Their workspaces are not removed for you. Once you have the commits, save any last edits with `jj -R <directory> st`, run `jj workspace forget <name>`, and delete the directory. Only do this for subagents you started.

## Removing a workspace

Commits and saved edits stay in the repository after a workspace is removed. Ignored files, and new files too large for jj to save, are deleted. ExitWorktree can't tell and always refuses the first time, so ask the user before passing `discard_changes: true`.
