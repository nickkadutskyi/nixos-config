{
  isDarwin,
  lib,
  pkgs,
  allowedSigners ? null,
  ...
}:
# toml
''
  [user]
  email = "nick@kadutskyi.com"
  name = "Nick Kadutskyi"

  [fsmonitor]
  backend = "watchman"
  watchman.register-snapshot-trigger = true

  [snapshot]
  max-new-file-size = 3097152

  # Commits are signed only by `jj git push` (revsets.git-sign-on-push). Every jj command,
  # even `jj log`, can snapshot the working copy, and signing there would ask
  # 1Password each time. Watchman's snapshots also run outside any Rex pane, so
  # they would ask on this machine instead of the one you sit at, and hold the
  # repo lock while they wait.
  [signing]
  behavior = "drop"
  backend = "ssh"
  key = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUOOm/kpbXdO0Zg7XzDK3W67QUCZ/jutXK8w+pgoZqq'

  ${
    if isDarwin then
      # toml
      ''
        [signing.backends.ssh]
        # This value will vary by OS and can be obtained by following this step:
        # https://developer.1password.com/docs/ssh/git-commit-signing/#step-1-configure-git-commit-signing-with-ssh
        program = "/Applications/1Password.app/Contents/MacOS/op-ssh-sign"
      ''
    else
      # toml
      ''
        [signing.backends.ssh]
        # This value will vary by OS and can be obtained by following this step:
        # https://developer.1password.com/docs/ssh/git-commit-signing/#step-1-configure-git-commit-signing-with-ssh
        program = "${lib.getExe' pkgs._1password-gui "op-ssh-sign"}"
      ''
  }
  ${lib.optionalString (allowedSigners != null) ''allowed-signers = "${allowedSigners}"''}

  [aliases]
  b = ["bookmark"]
  n = ["new"]

  r = ["rebase"]
  s = ["squash"]

  # Rebase the current bookmark onto the trunk.
  retrunk = ["rebase", "-d", "trunk()"]

  [revset-aliases]
  "closest_pushable(to)" = 'heads(::to & ~description(exact:"") & ~description(glob:"private:*") & (~empty() | merges()))'
  "fork_history(to, from)" = "fork_point(to | from)..@"

  [revsets]
  git-sign-on-push = "~signed() & mine()"
  bookmark-advance-to = 'closest_pushable(@)'

  [template-aliases]
  "format_timestamp(timestamp)" = "timestamp.ago()"
  # Bold the Conventional Commits type, e.g. "feat(scope)!:", in one-line summaries.
  "format_commit_description_summary(commit)" = """
  if(commit.description(),
    format_conventional_subject(commit.description().first_line()),
    label(if(commit.empty(), "empty"), description_placeholder),
  )
  """
  "format_conventional_subject(line)" = """
  if(line.match(regex:'^[a-z]+(\\([^)]*\\))?!?:'),
    label("conventional_type", line.match(regex:'^[a-z]+(\\([^)]*\\))?!?:'))
      ++ line.remove_prefix(line.match(regex:'^[a-z]+(\\([^)]*\\))?!?:')),
    line,
  )
  """

  [colors]
  "conventional_type" = { bold = true }

  [ui]
  default-command = "log"
  merge-editor = "neovim"
  # For split, squash -i, commit -i, restore -i and diffedit.
  diff-editor = "neovim"

  [git]
  private-commits = "description(glob:'private:*')"

  [remotes.origin]
  # Automatically track all bookmarks from origin
  auto-track-bookmarks = "glob:*"

  # diffview-plus.nvim as the diff editor and merge tool. The Neovim config
  # loads the plugin when one of its commands runs. `:wqa` accepts the result
  # and `:cq` cancels.
  [merge-tools.neovim]
  program = "nvim"
  # Everything starts included: undo what you don't want on the new side.
  # Keep $output: without it the unified layout has no old side, and `do`
  # empties the file.
  edit-args = ["-c", "DiffviewDiffDirs $left $right $output"]
  # OURS | result | THEIRS. The git markers also show the base, and the
  # mappings that choose a side only understand that style. The paths contain the
  # file's name, so escape them for names with spaces.
  merge-args = [
    "-c",
    'execute "DiffviewMergeFiles" join(map(["$output", "$left", "$right"], "fnameescape(v:val)"))',
  ]
  merge-tool-edits-conflict-markers = true
  conflict-marker-style = "git"
''
