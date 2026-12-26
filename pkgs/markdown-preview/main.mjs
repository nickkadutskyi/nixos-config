// Serves a Markdown file on localhost and shows it in this terminal with
// Ladybird's terminal mode. The page updates when the file is saved.
//
// Looks come from a theme: a CSS file in ~/.config/markdown-preview/themes,
// picked by "theme" in ../config.json. Themes can load the font files in
// ../fonts from /_/fonts/NAME, and ones installed on this machine from
// /_/installed/POSTSCRIPT-NAME. Nix writes all of them, see
// modules/home-manager/tools/markdown-preview.nix.
import { execFile, spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import tty from 'node:tty';
import { parseArgs, promisify } from 'node:util';

const run = promisify(execFile);
const die = (message) => {
  console.error(`markdown-preview: ${message}`);
  process.exit(1);
};

const usage = `Usage: markdown-preview [options] FILE

  --theme NAME              use another theme than the configured one
  --appearance light|dark   keep this appearance
  --start-appearance light|dark
                            start with this one, then follow the system.
                            Default: ask the terminal
  --title TEXT              name the pane this instead of FILE. Pages opened
                            from a link are named the same way
  --follow SOCKET           scroll like the editor that listens on this Unix
                            socket. It sends a line of JSON for each position,
                            see scrollToEditor in page.js
  --serve                   only print the address, don't open Ladybird`;
const { values: options, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    theme: { type: 'string' },
    appearance: { type: 'string' },
    'start-appearance': { type: 'string' },
    title: { type: 'string' },
    follow: { type: 'string' },
    serve: { type: 'boolean' },
    help: { type: 'boolean', short: 'h' },
  },
});
if (options.help) {
  console.log(usage);
  process.exit(0);
}
if (positionals.length !== 1) die(usage);
for (const name of ['appearance', 'start-appearance']) {
  if (options[name] && !['light', 'dark'].includes(options[name])) die(`--${name} is light or dark`);
}
if (!fs.statSync(positionals[0], { throwIfNoEntry: false })?.isFile()) die(`no such file: ${positionals[0]}`);

const file = fs.realpathSync(positionals[0]);
// The settings in the nvim repository have the same extensions
const isMarkdown = (name) => /\.(md|markdown|mdown|mkdn?|mdx)$/i.test(name);
if (!isMarkdown(file)) die(`not a Markdown file: ${file}`);
const config = path.join(process.env.XDG_CONFIG_HOME || path.join(os.homedir(), '.config'), 'markdown-preview');
const configFile = path.join(config, 'config.json');
const theme = options.theme ?? (fs.existsSync(configFile) ? JSON.parse(fs.readFileSync(configFile, 'utf8')).theme : '');
const themeFile = path.join(config, 'themes', `${path.basename(theme)}.css`);
if (!fs.existsSync(themeFile)) die(`no theme "${theme}" in ${path.dirname(themeFile)}`);

// Names the pane after the page it shows. FILE keeps the name it was asked for
// with. The others are relative to the same folder, unless FILE is absolute, or
// they are outside of that folder and FILE is not.
const title = (options.title ?? positionals[0]).replace(/\p{Cc}/gu, '');
const base = file.endsWith(path.sep + title) ? file.slice(0, -title.length) : fs.realpathSync('.');
const nameOf = (name) => {
  if (name === file) return title;
  const relative = path.relative(base, name);
  const outside = relative.startsWith('..') && !title.startsWith('..');
  return (path.isAbsolute(title) || outside ? name : relative).replace(/\p{Cc}/gu, '');
};
// The relay shows the titles once it runs, see relay.c
const pane = { title, relay: null };
const namePane = (name) => {
  if (!pane.relay || nameOf(name) === pane.title) return;
  pane.title = nameOf(name);
  pane.relay.write(`${pane.title}\n`);
};

// Links and images may point anywhere in the repository
const findRoot = (dir) => {
  if (['.git', '.jj'].some((name) => fs.existsSync(path.join(dir, name)))) return dir;
  return path.dirname(dir) === dir ? path.dirname(file) : findRoot(path.dirname(dir));
};
const root = findRoot(path.dirname(file));

// Asks the terminal for its background color and its cell height in pixels.
// Every terminal answers the last question (DA1), so nothing waits for long.
const askTerminal = () =>
  new Promise((resolve) => {
    if (!process.stdin.isTTY || !process.stdout.isTTY) return resolve('');
    const input = new tty.ReadStream(fs.openSync('/dev/tty', 'r'));
    const chunks = [];
    const done = () => {
      clearTimeout(timer);
      input.setRawMode(false);
      input.destroy();
      resolve(chunks.join(''));
    };
    const timer = setTimeout(done, 1000);
    input.setRawMode(true);
    input.on('data', (data) => {
      chunks.push(data.toString('latin1'));
      if (/\x1b\[\?[\d;]*c/.test(chunks.join(''))) done();
    });
    process.stdout.write('\x1b]11;?\x1b\\\x1b[16t\x1b[c');
  });

const escape = (text) => text.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
const unescape = (text) =>
  text.replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&amp;/g, '&');

const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'markdown-preview-'));
const highlighted = new Map();

// Colors code with Neovim: its parsers, and its colorscheme in light and dark.
// Themes can use those colors (--light, --dark) or style data-capture instead.
const highlight = async (blocks) => {
  const missing = blocks.filter((block) => !highlighted.has(block.lang + '\n' + block.code));
  if (!missing.length) return;
  const input = path.join(temp, 'blocks.json');
  const output = path.join(temp, 'colors.json');
  fs.writeFileSync(input, JSON.stringify(missing));
  fs.rmSync(output, { force: true });
  await run('nvim', ['--headless', '-n', '-i', 'NONE', '-c', `luafile ${import.meta.dirname}/highlight.lua`], {
    env: { ...process.env, PREVIEW_BLOCKS: input, PREVIEW_COLORS: output },
    timeout: 10000,
  }).catch(() => {});
  if (!fs.existsSync(output)) return;

  const { spans, colors } = JSON.parse(fs.readFileSync(output, 'utf8'));
  missing.forEach((block, index) => {
    const bytes = Buffer.from(block.code);
    const captures = new Array(bytes.length);
    for (const [start, end, capture] of spans[index]) captures.fill(capture, start, end);
    const parts = [];
    for (let start = 0, end = 0; start < bytes.length; start = end) {
      while (end < bytes.length && captures[end] === captures[start]) end++;
      const text = escape(bytes.subarray(start, end).toString());
      const capture = captures[start];
      const style = ['light', 'dark']
        .filter((mode) => colors[mode][capture])
        .map((mode) => `--${mode}:${colors[mode][capture].color}`);
      if (colors.light[capture]?.italic) style.push('font-style:italic');
      if (colors.light[capture]?.bold) style.push('font-weight:bold');
      parts.push(capture ? `<span data-capture="${escape(capture)}" style="${style.join(';')}">${text}</span>` : text);
    }
    highlighted.set(block.lang + '\n' + block.code, parts.join(''));
  });
};

const convert = async (source) => {
  const extensions = ['footnotes', 'table', 'strikethrough', 'autolink', 'tasklist'].flatMap((name) => ['-e', name]);
  const { stdout } = await run(process.env.CMARK_GFM ?? 'cmark-gfm', [...extensions, '--sourcepos', '--unsafe', source], {
    maxBuffer: 2 ** 27,
  });
  const blocks = [];
  const slugs = new Map();
  const html = stdout
    .replace(/<pre( data-sourcepos="[^"]*")?><code class="language-([^"]+)">([\s\S]*?)<\/code><\/pre>/g, (_, lines = '', lang, code) => {
      // Not class "mermaid", Mermaid would draw those itself, without our colors
      if (lang.toLowerCase() === 'mermaid') return `<pre class="diagram"${lines}>${code}</pre>`;
      return `<pre${lines}><code>\0${blocks.push({ lang: lang.toLowerCase(), code: unescape(code) }) - 1}\0</code></pre>`;
    })
    .replace(
      /<blockquote([^>]*)>\s*<p([^>]*)>\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]\s*/g,
      (_, quoteLines, lines, kind) =>
        `<blockquote class="alert alert-${kind.toLowerCase()}"${quoteLines}><p class="alert-title">${kind[0]}${kind.slice(1).toLowerCase()}</p><p${lines}>`,
    )
    .replace(/<p(?: data-sourcepos="[^"]*")?><\/p>/g, '')
    .replace(/<h([1-6])( data-sourcepos="[^"]*")?>([\s\S]*?)<\/h\1>/g, (_, level, lines = '', text) => {
      // The same anchors as GitHub, so tables of contents work
      const words = unescape(text.replace(/<[^>]*>/g, '')).trim().toLowerCase();
      const slug = words.replace(/[^\p{L}\p{N}\s_-]/gu, '').replace(/\s/g, '-');
      const count = slugs.get(slug) ?? 0;
      slugs.set(slug, count + 1);
      return `<h${level} id="${escape(count ? `${slug}-${count}` : slug)}"${lines}>${text}</h${level}>`;
    });
  await highlight(blocks);
  return html.replace(/\0(\d+)\0/g, (_, index) => {
    const block = blocks[index];
    return highlighted.get(block.lang + '\n' + block.code) ?? escape(block.code);
  });
};

// One at a time, they share the files Neovim reads and writes
const queue = { last: Promise.resolve() };
const render = (source) => {
  const next = queue.last.catch(() => {}).then(() => convert(source));
  queue.last = next;
  return next;
};

const images = {
  '.avif': 'image/avif',
  '.gif': 'image/gif',
  '.jpeg': 'image/jpeg',
  '.jpg': 'image/jpeg',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.webp': 'image/webp',
};
// Finds an installed font by its PostScript name. Ladybird only looks in some
// folders and misses, for example, fonts that a font manager activated.
const findFont = async (name) => {
  const script = `ObjC.import('AppKit');
    const url = $.NSFontDescriptor.fontDescriptorWithNameSize('${name}', 0).objectForKey('NSCTFontFileURLAttribute');
    url.isNil() ? '' : url.path.js`;
  const { stdout } =
    process.platform === 'darwin'
      ? await run('/usr/bin/osascript', ['-l', 'JavaScript', '-e', script])
      : await run('fc-list', [`:postscriptname=${name}`, '--format', '%{file}\n']);
  return stdout.split('\n')[0];
};

const watched = new Map();
// The last position the editor sent, for a page that loads later
const editor = { position: '' };
const modified = (name) => fs.statSync(name, { throwIfNoEntry: false })?.mtimeMs;
// Watches the folder, because saving often replaces the file. Waits a moment
// after a change, so a file that is still being written isn't read.
const watch = (name, check) => {
  const wait = { timer: null };
  const watcher = fs.watch(path.dirname(name), () => {
    wait.timer ??= setTimeout(() => {
      wait.timer = null;
      check();
    }, 50);
  });
  watcher.on('error', () => {});
};
const watchPage = (name) => {
  const state = { time: modified(name), clients: new Set() };
  watched.set(name, state);
  watch(name, () => {
    const time = modified(name);
    if (!time || time === state.time) return;
    state.time = time;
    for (const client of state.clients) client.write('data: changed\n\n');
  });
};

const respond = async (request, response) => {
  const url = new URL(request.url, 'http://localhost');
  // Keeps other websites from reading files through a DNS name of their own
  if (request.headers.host !== `127.0.0.1:${server.address().port}`) return response.writeHead(403).end();

  const asset = { '/_/page.js': 'page.js', '/_/mermaid.js': 'mermaid.min.js' }[url.pathname];
  if (asset) {
    response.writeHead(200, { 'content-type': 'text/javascript' });
    return response.end(fs.readFileSync(path.join(import.meta.dirname, asset)));
  }

  const pathname = decodeURIComponent(url.pathname);
  const installed = /^\/_\/installed\/([\w-]+)$/.exec(pathname)?.[1];
  if (installed || pathname.startsWith('/_/fonts/')) {
    const font = installed
      ? await findFont(installed).catch(() => '')
      : path.join(config, 'fonts', path.basename(pathname));
    if (!fs.statSync(font, { throwIfNoEntry: false })?.isFile()) return response.writeHead(404).end('Not found');
    response.writeHead(200, { 'content-type': 'font/sfnt' });
    return response.end(fs.readFileSync(font));
  }

  const name = path.join(root, pathname);
  const real = fs.existsSync(name) ? fs.realpathSync(name) : '';
  if (!real.startsWith(root + path.sep) && real !== file) return response.writeHead(404).end('Not found');
  if (images[path.extname(real).toLowerCase()]) {
    response.writeHead(200, { 'content-type': images[path.extname(real).toLowerCase()] });
    return response.end(fs.readFileSync(real));
  }
  if (!isMarkdown(real) || !fs.statSync(real).isFile()) return response.writeHead(404).end('Only Markdown files and images are shown');

  if (url.searchParams.has('events')) {
    response.writeHead(200, { 'content-type': 'text/event-stream' });
    response.write(':ok\n\n');
    if (!watched.has(real)) watchPage(real);
    namePane(real);
    watched.get(real).clients.add(response);
    if (real === file && editor.position) response.write(`event: scroll\ndata: ${editor.position}\n\n`);
    request.on('close', () => watched.get(real).clients.delete(response));
    return;
  }

  const content = await render(real);
  if (url.searchParams.has('content')) return response.end(content);
  response.writeHead(200, {
    'content-type': 'text/html; charset=utf-8',
    // Scripts in the Markdown file don't run
    'content-security-policy':
      "default-src 'none'; img-src * data:; font-src 'self' data:; style-src 'unsafe-inline'; connect-src 'self'; script-src 'self'",
  });
  response.end(`<!doctype html>
<html data-appearance="${shown.appearance}">
<meta charset="utf-8">
<title>${escape(path.basename(real))}</title>
<style>${fs.readFileSync(path.join(import.meta.dirname, 'page.css'), 'utf8')}</style>
<style>${fs.readFileSync(themeFile, 'utf8')}</style>
<body><main>${content}</main><script src="/_/page.js"></script></body>
</html>`);
};

// A new Rex split has a placeholder size until the app shows it, about half a
// second later. Its small cells would look like a screen that isn't Retina.
const isPlaceholder = (text) =>
  process.stdout.columns === 80 && process.stdout.rows === 24 && text.includes('\x1b[6;16;8t');
const askShownTerminal = async () => {
  const answer = await askTerminal();
  if (!isPlaceholder(answer)) return answer;
  await new Promise((resolve) => {
    process.stdout.once('resize', resolve);
    setTimeout(resolve, 2000);
  });
  return askTerminal();
};

// Names the pane after the file as it was asked for. The empty title gives the
// name back to the terminal.
if (!options.serve && process.stdout.isTTY) {
  process.stdout.write(`\x1b]2;${title}\x07`);
  process.on('exit', () => process.stdout.write('\x1b]2;\x07'));
}

// Finds the code colors while the terminal answers
render(file).catch(() => {});
const answer = await askShownTerminal();
const [, red, green, blue] = /rgba?:([\da-f]{2})[\da-f]*\/([\da-f]{2})[\da-f]*\/([\da-f]{2})/i.exec(answer) ?? [];
const brightness = red ? parseInt(red, 16) * 0.299 + parseInt(green, 16) * 0.587 + parseInt(blue, 16) * 0.114 : 255;
const shown = {
  appearance: options.appearance ?? options['start-appearance'] ?? (brightness < 128 ? 'dark' : 'light'),
};
// Terminals don't report their scale. Text this tall means a Retina screen.
const height = isPlaceholder(answer) ? undefined : /\x1b\[6;(\d+);/.exec(answer)?.[1];
const scale = Number(height ?? 32) >= 24 ? 2 : 1;

const server = http.createServer((request, response) => {
  respond(request, response).catch((error) => {
    if (!response.headersSent) response.writeHead(500);
    response.end(String(error.message));
  });
});
const show = (appearance) => {
  if (options.appearance || appearance === shown.appearance) return;
  shown.appearance = appearance;
  for (const { clients } of watched.values()) {
    for (const client of clients) client.write(`event: appearance\ndata: ${appearance}\n\n`);
  }
};

// Most terminals tell when they change between light and dark, see relay.c.
// For the others, services.tool-theme in nixos-config keeps this file at the
// system's light or dark. Only changes count, the preview may have started with
// another one.
const terminal = { reports: false };
const systemFile = path.join(config, 'appearance');
const readSystem = async () => (await fs.promises.readFile(systemFile, 'utf8').catch(() => '')).trim();
const system = { appearance: await readSystem() };
const followSystem = async () => {
  const appearance = await readSystem();
  if (!['light', 'dark'].includes(appearance) || appearance === system.appearance) return;
  system.appearance = appearance;
  show(appearance);
};

watch(systemFile, () => {
  if (!options.appearance && !terminal.reports) followSystem();
});
process.on('exit', () => fs.rmSync(temp, { recursive: true, force: true }));

// The editor notices that the preview is gone when this connection closes
if (options.follow) {
  const socket = net.connect(options.follow);
  const lines = readline.createInterface({ input: socket });
  for (const source of [socket, lines]) source.on('error', () => {});
  lines.on('line', (position) => {
    editor.position = position;
    for (const client of watched.get(file)?.clients ?? []) client.write(`event: scroll\ndata: ${position}\n\n`);
  });
}
for (const signal of ['SIGHUP', 'SIGTERM', 'SIGINT']) process.on(signal, () => process.exit(1));

server.listen(0, '127.0.0.1', () => {
  const relative = path.relative(root, file).split(path.sep).map(encodeURIComponent).join('/');
  const address = `http://127.0.0.1:${server.address().port}/${relative}`;
  if (options.serve) return console.log(address);

  const app = '/Applications/Ladybird.app/Contents/MacOS/Ladybird';
  // Its own profile, so it doesn't share one with an open Ladybird window
  const profile = path.join(process.env.XDG_STATE_HOME || path.join(os.homedir(), '.local/state'), 'markdown-preview');
  fs.mkdirSync(profile, { recursive: true });
  const ladybird = spawn(
    path.join(import.meta.dirname, 'relay'),
    [
      fs.existsSync(app) ? app : 'Ladybird',
      '--headless=terminal',
      '--device-pixel-ratio',
      String(scale),
      '--profile-path',
      profile,
      address,
    ],
    { stdio: ['inherit', 'inherit', 'inherit', 'pipe'] },
  );
  pane.relay = ladybird.stdio[3];
  pane.relay.on('error', () => {});
  readline.createInterface({ input: pane.relay }).on('line', (line) => {
    terminal.reports = true;
    if (line !== 'supported') show(line);
  });
  ladybird.on('exit', (code) => {
    if (code === 127) die('Ladybird is not installed');
    process.exit(code ?? 0);
  });
  process.on('exit', () => ladybird.kill());
});
