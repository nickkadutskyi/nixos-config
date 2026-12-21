// Switches the `jb` theme between config-light.toml and config-dark.toml to
// match this terminal, like Neovim's 'background' detection. Hunk subscribes
// to DEC mode 2031 and asks for the background color (OSC 11) at startup, on
// SIGWINCH and on each `CSI ? 997 ; 1|2 n` notification. This extension
// reads the same input, so a Rex client with another appearance than the
// host gets its own theme.
//
// Hunk can't select a theme for one process, but it reads config.toml from
// $XDG_CONFIG_HOME on every reload. So this process points XDG_CONFIG_HOME
// at a mirror of ~/.config whose hunk/config.toml is the wanted file, then
// reloads the review. Every other entry links to ~/.config, so git and jj
// keep their configs.
//
// Without reports from the terminal, it follows tool-theme's
// config-active.toml link instead.
import {
  lstatSync,
  mkdirSync,
  readdirSync,
  readlinkSync,
  realpathSync,
  symlinkSync,
  unlinkSync,
  watch,
  type FSWatcher,
} from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import type { ExtensionEventContext, HunkExtensionAPI } from "hunkdiff/extension";

type Mode = "light" | "dark";

// A cwd change re-runs the factory after XDG_CONFIG_HOME already points at
// a mirror, so keep the original directory outside the module.
const state = ((globalThis as Record<symbol, unknown>)[Symbol.for("hunk-theme-reload")] ??= {
  configHome: process.env.XDG_CONFIG_HOME || join(homedir(), ".config"),
}) as { configHome: string };
const configHome = state.configHome;
const hunkDir = join(configHome, "hunk");
const cacheHome = process.env.XDG_CACHE_HOME || join(homedir(), ".cache");
const NOTIFICATION = /\x1b\[\?997;([12])n/;
const BACKGROUND = /\x1b\]11;(?:rgb:([0-9a-f]{1,4})\/([0-9a-f]{1,4})\/([0-9a-f]{1,4})|#([0-9a-f]{6}))/i;

function channel(hex: string) {
  return Number.parseInt(hex, 16) / (16 ** hex.length - 1);
}

// Same relative-luminance cut as Hunk's own `auto` theme.
function modeFor(r: number, g: number, b: number): Mode {
  const [lr, lg, lb] = [r, g, b].map((c) => (c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4));
  return 0.2126 * lr + 0.7152 * lg + 0.0722 * lb > 0.5 ? "light" : "dark";
}

function backgroundMode(input: string): Mode | undefined {
  const m = BACKGROUND.exec(input);
  if (!m) return undefined;
  if (m[4]) {
    const n = Number.parseInt(m[4], 16);
    return modeFor(((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255);
  }
  return modeFor(channel(m[1]), channel(m[2]), channel(m[3]));
}

function link(target: string, path: string) {
  try {
    if (readlinkSync(path) === target) return;
    unlinkSync(path);
  } catch {
    try {
      lstatSync(path);
      return; // A real file or directory: leave it alone.
    } catch {}
  }
  symlinkSync(target, path);
}

// Rebuilt each time, so new ~/.config entries show up in the mirror.
function mirror(mode: Mode) {
  const root = join(cacheHome, "hunk-theme", mode);
  mkdirSync(join(root, "hunk"), { recursive: true });
  for (const name of readdirSync(configHome)) {
    if (name !== "hunk") link(join(configHome, name), join(root, name));
  }
  for (const name of readdirSync(hunkDir)) {
    if (name !== "config.toml") link(join(hunkDir, name), join(root, "hunk", name));
  }
  link(join(hunkDir, `config-${mode}.toml`), join(root, "hunk", "config.toml"));
  return root;
}

function realpath(path: string) {
  try {
    return realpathSync(path);
  } catch {
    return undefined;
  }
}

export default function (hunk: HunkExtensionAPI) {
  let ctx: ExtensionEventContext | undefined;
  let terminalMode: Mode | undefined;
  let watcher: FSWatcher | undefined;
  let linkTimer: ReturnType<typeof setTimeout> | undefined;
  let hostTarget = realpath(join(hunkDir, "config-active.toml"));
  // The file the running review's `jb` came from.
  let loaded = realpath(join(process.env.XDG_CONFIG_HOME || configHome, "hunk", "config.toml"));

  const reload = () => void ctx?.review.requestReload();

  const applyTerminalMode = (mode: Mode) => {
    terminalMode = mode;
    try {
      process.env.XDG_CONFIG_HOME = mirror(mode);
    } catch (error) {
      ctx?.notify(`theme-reload: ${String(error)}`, "warning");
      return;
    }
    const wanted = realpath(join(hunkDir, `config-${mode}.toml`));
    if (wanted && wanted !== loaded) {
      loaded = wanted;
      reload();
    }
  };

  const onInput = (chunk: Buffer | string) => {
    const text = typeof chunk === "string" ? chunk : chunk.toString("latin1");
    // A notification makes Hunk ask for the background, so it could be
    // skipped, but some terminals don't answer OSC 11.
    const note = NOTIFICATION.exec(text);
    const mode = backgroundMode(text) ?? (note ? (note[1] === "1" ? "dark" : "light") : undefined);
    if (mode && mode !== terminalMode) applyTerminalMode(mode);
  };

  let listening = false;
  hunk.on("startup", (_event, next) => {
    ctx = next;
    if (listening) return;
    listening = true;
    // Attach after the renderer does, so this never starts stdin early.
    process.stdin.on("data", onInput);
    // Hunk probes the background at launch before extensions load, so ask
    // it to probe once more, as after a resize.
    process.kill(process.pid, "SIGWINCH");
  });
  hunk.on("changeset_loaded", (_event, next) => {
    ctx = next;
  });
  hunk.on("session_reload", (_event, next) => {
    ctx = next;
  });

  try {
    // `ln -sf` replaces the link, so watch the directory, not the file.
    watcher = watch(hunkDir, (_type, name) => {
      if (name !== null && name !== "config-active.toml") return;
      clearTimeout(linkTimer);
      linkTimer = setTimeout(() => {
        const next = realpath(join(hunkDir, "config-active.toml"));
        if (!next || next === hostTarget) return;
        hostTarget = next;
        // The terminal's own reports win once there are any.
        if (terminalMode || next === loaded) return;
        loaded = next;
        reload();
      }, 150);
    });
  } catch {
    // No config directory: nothing to follow.
  }

  hunk.on("shutdown", () => {
    clearTimeout(linkTimer);
    watcher?.close();
    process.stdin.off("data", onInput);
  });
}
