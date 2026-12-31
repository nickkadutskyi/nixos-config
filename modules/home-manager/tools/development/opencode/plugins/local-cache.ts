// llama.cpp reuses what it has already read, but only up to the first
// difference. OpenCode puts the folder and the date before the tools, so Muse
// Glimmer reads all 9,000 tokens again in every new folder. For the models on
// kb-rog0 and mini0, this moves what differs between folders, days and machines
// into the first message, after everything that stays the same.
import { realpathSync } from "node:fs"
import { homedir } from "node:os"
import { Plugin } from "@opencode/plugin"

const providers = ["kb-rog0", "mini0"]
const moved = ["core/date", "core/environment", "core/temp-dir"]

function ownInstructions(): string {
  try {
    return realpathSync(`${homedir()}/.config/opencode/AGENTS.md`)
  } catch {
    return ""
  }
}

export default Plugin.define({
  id: "local-cache",
  async setup(ctx) {
    const own = ownInstructions()

    const move = (event: { system: any[]; messages: any[] }) => {
      const first = event.messages.find((message) => message.role === "user")
      if (!first || !Array.isArray(first.content)) return
      const texts: string[] = []
      for (const part of event.system) {
        for (const { key, text } of part.metadata?.experimental?.instructions ?? []) {
          // AGENTS.md files: mine is the same everywhere, a project's isn't.
          const pieces: string[] =
            key === "core/instructions"
              ? text
                  .split(/^(?=Instructions from: )/m)
                  .filter((piece: string) => !piece.startsWith(`Instructions from: ${own}\n`))
              : moved.includes(key)
                ? [text]
                : []
          for (const piece of pieces) {
            if (!piece.trim() || !part.text.includes(piece)) continue
            part.text = part.text.replace(piece, () => "")
            texts.push(piece.trim())
          }
        }
        part.text = part.text.trimEnd()
      }
      if (texts.length === 0) return
      first.content = [
        { type: "text", text: `<system-reminder>\n${texts.join("\n\n")}\n</system-reminder>\n\n` },
        ...first.content,
      ]
    }

    for (const providerID of providers) {
      await ctx.session.hook("context", move, { providerID })
      await ctx.session.hook("compaction", move, { providerID })
      await ctx.session.hook("generate", move, { providerID })
    }
  },
})
