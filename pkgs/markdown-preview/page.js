// Runs in the previewed page: draws Mermaid diagrams, opens them full screen,
// loads saved changes, and scrolls like the editor.
const diagrams = new Map();
const root = document.documentElement;

const loadMermaid = () =>
  new Promise((resolve, reject) => {
    if (window.mermaid) return resolve();
    const script = document.createElement('script');
    script.src = '/_/mermaid.js';
    script.onload = resolve;
    script.onerror = reject;
    document.head.append(script);
  });

// Themes set the diagram colors, see the variables in the theme's CSS
const setColors = () => {
  const style = getComputedStyle(root);
  const color = (name) => style.getPropertyValue(`--${name}`).trim();
  window.mermaid.initialize({
    startOnLoad: false,
    securityLevel: 'strict',
    suppressErrorRendering: true,
    theme: 'base',
    themeVariables: {
      darkMode: root.dataset.appearance === 'dark',
      background: color('background'),
      mainBkg: color('panel'),
      primaryColor: color('panel'),
      primaryTextColor: color('text'),
      primaryBorderColor: color('link'),
      secondaryColor: color('panel'),
      tertiaryColor: color('background'),
      lineColor: color('muted'),
      textColor: color('text'),
      edgeLabelBackground: color('background'),
      noteBkgColor: color('mark'),
      noteTextColor: color('text'),
      fontFamily: getComputedStyle(document.body).fontFamily,
      fontSize: '14px',
    },
  });
};

const drawDiagrams = async (main) => {
  const blocks = [...main.querySelectorAll('pre.diagram')];
  if (!blocks.length) return;
  // The boxes are sized to fit their text, in the theme's font
  await document.fonts.ready;
  await loadMermaid();
  setColors();
  for (const block of blocks) {
    const source = block.textContent;
    // Diagrams keep the colors they were drawn with
    const key = `${root.dataset.appearance}\n${source}`;
    if (!diagrams.has(key)) {
      const drawn = await window.mermaid.render(`diagram-${diagrams.size}`, source).catch((error) => ({ error }));
      if (drawn.error) {
        // Keep the source and say what is wrong with it
        const message = document.createElement('p');
        message.className = 'diagram-error';
        message.textContent = `Mermaid: ${drawn.error.message}`;
        block.after(message);
        continue;
      }
      diagrams.set(key, drawn.svg);
    }
    const figure = document.createElement('div');
    figure.className = 'diagram';
    figure.dataset.sourcepos = block.dataset.sourcepos ?? '';
    figure.innerHTML = diagrams.get(key);
    figure.style.setProperty('--width', `${figure.firstElementChild.viewBox.baseVal.width}px`);
    block.replaceWith(figure);
  }
};

// Shows a diagram over the page, with the clicked point in the middle
const full = { index: -1, view: null, drag: null };
const closeFull = () => {
  full.view?.remove();
  full.view = null;
};
const openFull = (figure, x = 0.5, y = 0.5) => {
  closeFull();
  full.index = [...document.querySelectorAll('div.diagram')].indexOf(figure);
  full.view = document.createElement('div');
  full.view.className = 'diagram-full';
  full.view.tabIndex = -1;
  full.view.style.setProperty('--width', figure.style.getPropertyValue('--width'));
  full.view.append(figure.firstElementChild.cloneNode(true));
  document.body.append(full.view);
  full.view.scrollLeft = full.view.scrollWidth * x - full.view.clientWidth / 2;
  full.view.scrollTop = full.view.scrollHeight * y - full.view.clientHeight / 2;
  full.view.focus();
};
document.addEventListener('click', (event) => {
  // The end of a drag is not a click
  if (full.drag?.moved) return;
  if (full.view) return closeFull();
  const figure = event.target.closest('div.diagram');
  if (!figure || event.target.closest('a')) return;
  const box = figure.firstElementChild.getBoundingClientRect();
  openFull(figure, (event.clientX - box.left) / box.width, (event.clientY - box.top) / box.height);
});
document.addEventListener('keydown', (event) => {
  if (event.key === 'Escape') closeFull();
});
document.addEventListener('mousedown', (event) => {
  full.drag = { x: event.clientX, y: event.clientY, moved: false };
  if (full.view) event.preventDefault();
});
document.addEventListener('mousemove', (event) => {
  if (!full.view || !full.drag || !event.buttons) return;
  const [x, y] = [event.clientX - full.drag.x, event.clientY - full.drag.y];
  if (!full.drag.moved && Math.hypot(x, y) < 5) return;
  full.view.scrollBy(-x, -y);
  full.drag = { x: event.clientX, y: event.clientY, moved: true };
});

// Follows the editor until the page is scrolled by hand, and again when the
// editor scrolls or its cursor moves. `points` are the places of source lines on the page.
const follow = { position: null, active: false, points: null, frame: 0 };
const findPoints = (total) => {
  const points = [{ line: 1, y: 0 }];
  for (const block of document.querySelectorAll('main [data-sourcepos]')) {
    const [, first, last] = /^(\d+):\d+-(\d+):/.exec(block.dataset.sourcepos) ?? [];
    // Footnotes are at the end of the page, wherever their source is
    if (!first || block.closest('.footnotes')) continue;
    const box = block.getBoundingClientRect();
    if (!box.height) continue;
    // The first line is at the top of the page, with the space above the text
    if (Number(first) > 1) points.push({ line: Number(first), y: box.top + scrollY });
    if (!block.querySelector('[data-sourcepos]')) points.push({ line: Number(last) + 1, y: box.bottom + scrollY });
  }
  points.push({ line: total + 1, y: root.scrollHeight });
  return points.sort((a, b) => a.line - b.line || a.y - b.y);
};
// The position is { line, at, total }: `line` of `total` lines, with a fraction,
// belongs `at` this part of the window's height, from 0 (top) to 1 (bottom)
const place = (line) => {
  const next = follow.points.findIndex((point) => point.line > line);
  const after = follow.points.at(next);
  const before = follow.points.at(next === -1 ? -1 : next - 1);
  const part = after.line > before.line ? (line - before.line) / (after.line - before.line) : 0;
  return before.y + (after.y - before.y) * part;
};
const scrollToEditor = () => {
  if (!follow.active) return;
  const { line, at, total } = follow.position;
  follow.points ??= findPoints(total);
  const y = place(line) - innerHeight * at;
  const top = place(Math.floor(line));
  const bottom = place(Math.floor(line) + 1);
  // Shows all of the line if it fits
  const fits = bottom - top <= innerHeight;
  scrollTo(scrollX, fits ? Math.min(top, Math.max(bottom - innerHeight, y)) : y);
};
for (const type of ['wheel', 'mousedown', 'keydown']) {
  document.addEventListener(type, () => {
    follow.active = false;
  });
}
// Diagrams, images and the size of the pane move the lines
new ResizeObserver(() => {
  follow.points = null;
  scrollToEditor();
}).observe(document.body);

const update = async () => {
  const response = await fetch('?content');
  if (!response.ok) return;
  const main = document.createElement('main');
  main.innerHTML = await response.text();
  // Drawn before it is shown, so the page keeps its scroll position
  await drawDiagrams(main);
  document.querySelector('main').replaceWith(main);
  follow.points = null;
  scrollToEditor();
  if (!full.view) return;
  // Keep showing the same diagram, as it is now
  const { scrollLeft, scrollTop } = full.view;
  const figure = document.querySelectorAll('div.diagram')[full.index];
  if (!figure) return closeFull();
  openFull(figure);
  full.view.scrollTo(scrollLeft, scrollTop);
};

// One at a time, so an older update can't replace a newer one
const queue = { last: drawDiagrams(document.querySelector('main')) };
const enqueue = () => {
  queue.last = queue.last.catch(() => {}).then(update);
};
const events = new EventSource('?events');
events.onmessage = enqueue;
events.addEventListener('scroll', (event) => {
  follow.position = JSON.parse(event.data);
  follow.active = true;
  cancelAnimationFrame(follow.frame);
  follow.frame = requestAnimationFrame(scrollToEditor);
});
events.addEventListener('appearance', (event) => {
  root.dataset.appearance = event.data;
  enqueue();
});
