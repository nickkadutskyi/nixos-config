# Version control

These rules apply when the repository root has a `.jj` directory. Use jj there, even though `.git` is there too and other instructions mention git. In a repository without `.jj`, use git as usual.

## How jj differs from git

- The working copy is a commit, `@`. Every jj command saves your edits into it, so there is no staging and nothing to stash.
- Git reports a detached HEAD. That is normal, so don't create a branch to fix it.
- Bookmarks are jj's branches. They don't move when you commit.
- Conflicts don't stop a rebase or a merge. jj records them in the commit and you can resolve them later: `jj new <rev>`, edit the conflict markers, then `jj squash`. Find them with `jj log -r 'conflicts()'`.

## Commands

- Look around: `jj st`, `jj diff`, `jj log`, `jj show <rev>`.
- Finish a change: `jj commit -m "message"`. Add paths at the end to commit only those files.
- Start separate work: `jj new 'trunk()'`. Use `jj new <rev>` to build on a revision.
- Fix up earlier commits: `jj squash -u` moves `@` into its parent. `jj absorb` moves each edit into the commit that last changed those lines.
- Move commits: `jj rebase -s <rev> -d <destination>`.
- Push only when asked: `jj bookmark advance`, then `jj git push`. For a new branch, use `jj bookmark create <name> -r @-`, then `jj git push -b <name>`.
- `gh` and git commands that only read, such as `git log`, `git blame` and `git grep`, are fine. Don't use git to commit, switch, reset, rebase or stash.

## Pitfalls

- Some commands open an editor and hang. Pass `-m` to `jj describe`, `jj commit` and `jj split`, and `-m` or `-u` to `jj squash`. Don't use `-i`, `jj resolve` or `jj diffedit`.
- `jj edit` takes a revision, not a file. To change a file, just edit it.
- `jj new --after` and `--before` insert a commit into existing history and rebase everything above it. They are not for starting parallel work.
- Don't pass `--ignore-immutable`. Those commits are already shared.

## Undoing

- `jj op log` lists every operation with the command that made it, and `jj evolog -r <rev>` lists earlier versions of a change. Work that seems lost is usually in one of them.
- `jj undo` undoes the last operation. Running it again goes one further back, and `jj redo` goes forward again. `jj op revert <operation>` undoes one specific operation.
- Don't run `jj op restore` unless the user asks for it. It rolls back the whole repository, including what other sessions did since then.
