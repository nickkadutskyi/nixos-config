// Makes OpenCode's worktrees the way Claude Code's are made here: a jj workspace
// in a jj repo, a git worktree elsewhere, both in .claude/worktrees/<name>. The
// work is done by pkgs/claude-worktree.nix, which Claude Code's hooks run too.
import { execFile } from "node:child_process"
import { basename } from "node:path"
import { Plugin, Worktree } from "@opencode/plugin"

// Nix puts the path here.
const script = "@claudeWorktree@"

function run(action: string, input: object, signal: AbortSignal, cwd?: string): Promise<string[]> {
  return new Promise((resolve, reject) => {
    const child = execFile(script, [action], { cwd, signal }, (error, stdout, stderr) => {
      if (!error) return resolve(stdout.split("\n").filter(Boolean))
      const message = stderr.trim() || error.message
      // 3: removing it would lose edits, so OpenCode has to ask first.
      reject(new Worktree.OperationError({ message, forceRequired: error.code === 3 }))
    })
    child.stdin?.end(JSON.stringify(input))
  })
}

export default Plugin.define({
  id: "worktree",
  async setup(ctx) {
    await ctx.worktree.transform((editor) => {
      editor.add({
        id: "claude-worktree",
        async create({ sourceDirectory, directory, branch }, { signal }) {
          const [created] = await run("create", { name: basename(directory), base: branch }, signal, sourceDirectory)
          return { directory: created }
        },
        async remove({ directory, force }, { signal }) {
          await run("remove", { worktree_path: directory, force }, signal)
        },
        async list(sourceDirectory, { signal }) {
          const [root, ...worktrees] = await run("list", {}, signal, sourceDirectory)
          return [
            { directory: root, type: "root" as const },
            ...worktrees.map((directory) => ({ directory, type: "worktree" as const })),
          ]
        },
      })
    })
  },
})
