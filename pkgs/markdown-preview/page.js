// Runs in the previewed page: draws Mermaid diagrams and loads saved changes.
const diagrams = new Map();

const loadMermaid = () =>
  new Promise((resolve, reject) => {
    if (window.mermaid) return resolve();
    const script = document.createElement('script');
    script.src = '/_/mermaid.js';
    script.onload = () => {
      // Themes set the diagram colors, see the variables in the theme's CSS
      const style = getComputedStyle(document.documentElement);
      const color = (name) => style.getPropertyValue(`--${name}`).trim();
      window.mermaid.initialize({
        startOnLoad: false,
        securityLevel: 'strict',
        suppressErrorRendering: true,
        theme: 'base',
        themeVariables: {
          darkMode: document.documentElement.dataset.appearance === 'dark',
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
      resolve();
    };
    script.onerror = reject;
    document.head.append(script);
  });

const drawDiagrams = async (main) => {
  const blocks = [...main.querySelectorAll('pre.diagram')];
  if (!blocks.length) return;
  // The boxes are sized to fit their text, in the theme's font
  await document.fonts.ready;
  await loadMermaid();
  for (const block of blocks) {
    const source = block.textContent;
    if (!diagrams.has(source)) {
      const drawn = await window.mermaid.render(`diagram-${diagrams.size}`, source).catch((error) => ({ error }));
      if (drawn.error) {
        // Keep the source and say what is wrong with it
        const message = document.createElement('p');
        message.className = 'diagram-error';
        message.textContent = `Mermaid: ${drawn.error.message}`;
        block.after(message);
        continue;
      }
      diagrams.set(source, drawn.svg);
    }
    const figure = document.createElement('div');
    figure.className = 'diagram';
    figure.innerHTML = diagrams.get(source);
    block.replaceWith(figure);
  }
};

const update = async () => {
  const response = await fetch('?content');
  if (!response.ok) return;
  const main = document.createElement('main');
  main.innerHTML = await response.text();
  // Drawn before it is shown, so the page keeps its scroll position
  await drawDiagrams(main);
  document.querySelector('main').replaceWith(main);
};

drawDiagrams(document.querySelector('main'));
new EventSource('?events').onmessage = update;
