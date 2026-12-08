import './embed.js';
import './poster.js?v=19';

// Repaint milktea-view canvases once Geist Mono finishes loading.
Promise.all([
  document.fonts.load('12px "Geist Mono"'),
  document.fonts.load('bold 12px "Geist Mono"'),
]).then(() => {
  for (const view of document.querySelectorAll('milktea-view')) {
    if (view.engine) view.engine.repaint = true;
  }
});

// Sticky header surface separation once scrolled.
const header = document.querySelector('.site-nav, .console-nav');
if (header) {
  const updateScrolled = () => {
    header.dataset.scrolled = window.scrollY > 12 ? 'true' : 'false';
  };
  updateScrolled();
  window.addEventListener('scroll', updateScrolled, { passive: true });
}

// Standalone restart buttons inside .demo-surface.
for (const surface of document.querySelectorAll('.demo-surface')) {
  const view = surface.querySelector('milktea-view');
  const button = surface.querySelector('.restart');
  if (!view || !button) continue;
  button.addEventListener('click', () => {
    button.disabled = true;
    view.restart();
  });
  view.addEventListener('ready', () => { button.disabled = false; });
  view.addEventListener('error', () => { button.disabled = false; });
}

function nudgeViews(root) {
  requestAnimationFrame(() => {
    for (const view of root.querySelectorAll('milktea-view')) {
      if (view.engine) view.engine.repaint = true;
    }
  });
}

// Code / Preview tabs inside .code-window.
for (const win of document.querySelectorAll('.code-window')) {
  const tabs = [...win.querySelectorAll('[role="tab"]')];
  if (!tabs.length) continue;
  const view = win.querySelector('milktea-view');
  const code = win.querySelector('[data-code-src]');
  const preview = win.querySelector('.demo-preview');

  if (code && preview) {
    new ResizeObserver(() => {
      if (!preview.hidden) {
        const h = preview.getBoundingClientRect().height;
        if (h > 0) code.style.height = `${h}px`;
      }
    }).observe(preview);
  }

  async function loadCode() {
    if (!code || code.dataset.loaded) return;
    code.dataset.loaded = 'loading';
    code.setAttribute('aria-busy', 'true');
    code.textContent = 'Loading source...';
    try {
      const response = await fetch(code.dataset.codeSrc, { cache: 'no-cache' });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      code.innerHTML = await response.text();
      code.dataset.loaded = 'true';
    } catch {
      delete code.dataset.loaded;
      code.textContent = 'Could not load source. Open Code again to retry.';
    } finally {
      code.removeAttribute('aria-busy');
    }
  }

  function selectTab(tab) {
    if (code && preview && !preview.hidden) {
      const h = preview.getBoundingClientRect().height;
      if (h > 0) code.style.height = `${h}px`;
    }
    for (const item of tabs) {
      const selected = item === tab;
      item.setAttribute('aria-selected', String(selected));
      item.tabIndex = selected ? 0 : -1;
      const panel = document.getElementById(item.getAttribute('aria-controls'));
      if (panel) {
        panel.hidden = !selected;
        if (selected) nudgeViews(panel);
      }
    }
    if (tab.getAttribute('aria-controls')?.endsWith('-code')) loadCode();
  }

  for (const [index, tab] of tabs.entries()) {
    tab.addEventListener('click', () => {
      selectTab(tab);
      if (view?.engine && tab.getAttribute('aria-controls')?.endsWith('-preview')) {
        view.canvas?.focus({ preventScroll: true });
      }
    });
    tab.addEventListener('keydown', (event) => {
      const next = event.key === 'ArrowRight' ? (index + 1) % tabs.length
        : event.key === 'ArrowLeft' ? (index + tabs.length - 1) % tabs.length
        : event.key === 'Home' ? 0
        : event.key === 'End' ? tabs.length - 1
        : null;
      if (next === null) return;
      event.preventDefault();
      selectTab(tabs[next]);
      tabs[next].focus();
    });
  }
}

// Generic segmented switchers ([data-switcher]).
for (const switcher of document.querySelectorAll('[data-switcher]')) {
  const buttons = [...switcher.querySelectorAll('[role="tab"]')];
  if (!buttons.length) continue;

  function activate(targetBtn) {
    for (const btn of buttons) {
      const active = btn === targetBtn;
      btn.setAttribute('aria-selected', String(active));
      btn.tabIndex = active ? 0 : -1;
      const panelId = btn.getAttribute('aria-controls');
      const panel = panelId ? document.getElementById(panelId) : null;
      if (panel) {
        panel.hidden = !active;
        if (active) nudgeViews(panel);
      }
    }
  }

  for (const [index, btn] of buttons.entries()) {
    btn.addEventListener('click', () => activate(btn));
    btn.addEventListener('keydown', (event) => {
      const next = event.key === 'ArrowRight' ? (index + 1) % buttons.length
        : event.key === 'ArrowLeft' ? (index + buttons.length - 1) % buttons.length
        : event.key === 'Home' ? 0
        : event.key === 'End' ? buttons.length - 1
        : null;
      if (next === null) return;
      event.preventDefault();
      activate(buttons[next]);
      buttons[next].focus();
    });
  }
}

// Proposal B: Full-viewport interactive Engine Console dock ([data-console]).
for (const consoleEl of document.querySelectorAll('[data-console]')) {
  const items = [...consoleEl.querySelectorAll('[data-demo-src]')];
  const view = consoleEl.querySelector('#console-view');
  const codePanel = consoleEl.querySelector('#console-code');
  const previewPanel = consoleEl.querySelector('#console-preview');
  const fileEl = consoleEl.querySelector('#console-file');
  const sizeEl = consoleEl.querySelector('#console-size');
  const hintEl = consoleEl.querySelector('#console-hint');
  const sourceEl = consoleEl.querySelector('#console-source');
  const modeTabs = [...consoleEl.querySelectorAll('[data-console-mode]')];
  const restartBtn = consoleEl.querySelector('#console-restart');

  let currentCodeSrc = '';
  let currentInlineId = '';

  async function renderCode() {
    if (!codePanel) return;
    if (currentInlineId) {
      const tpl = document.getElementById(currentInlineId);
      codePanel.innerHTML = tpl ? tpl.innerHTML : '';
      return;
    }
    if (!currentCodeSrc) {
      codePanel.innerHTML = '<pre><code>// Full source available on GitHub via the link below.</code></pre>';
      return;
    }
    codePanel.textContent = 'Loading source...';
    try {
      const response = await fetch(currentCodeSrc, { cache: 'no-cache' });
      if (!response.ok) throw new Error(`HTTP ${response.status}`);
      codePanel.innerHTML = await response.text();
    } catch {
      codePanel.textContent = 'Could not load source.';
    }
  }

  function setMode(mode) {
    for (const tab of modeTabs) {
      const active = tab.dataset.consoleMode === mode;
      tab.setAttribute('aria-selected', String(active));
      tab.tabIndex = active ? 0 : -1;
    }
    if (previewPanel) previewPanel.hidden = mode !== 'preview';
    if (codePanel) codePanel.hidden = mode !== 'code';
    if (mode === 'code') {
      void renderCode();
    } else if (view?.engine) {
      requestAnimationFrame(() => { view.engine.repaint = true; });
    }
  }

  function selectDemo(btn) {
    for (const item of items) {
      const active = item === btn;
      item.setAttribute('aria-selected', String(active));
      item.tabIndex = active ? 0 : -1;
    }

    const d = btn.dataset;
    if (fileEl) fileEl.textContent = d.demoFile || '';
    if (sizeEl) sizeEl.textContent = d.demoSize || '';
    if (hintEl) hintEl.textContent = d.demoHint || '';
    if (sourceEl && d.demoRepo) sourceEl.href = d.demoRepo;
    currentCodeSrc = d.demoCode || '';
    currentInlineId = d.demoInline || '';

    if (view) {
      const attrs = [
        ['cols', d.demoCols],
        ['rows', d.demoRows],
        ['cell-width', d.demoCellW],
        ['cell-height', d.demoCellH],
        ['font-size', d.demoFontSize],
        ['fit', d.demoFit],
        ['label', d.demoLabel],
      ];
      for (const [attr, val] of attrs) {
        if (val) view.setAttribute(attr, val);
        else view.removeAttribute(attr);
      }
      view.setAttribute('src', d.demoSrc);
    }

    setMode('preview');
  }

  for (const [index, btn] of items.entries()) {
    btn.addEventListener('click', () => selectDemo(btn));
    btn.addEventListener('keydown', (event) => {
      const next = event.key === 'ArrowDown' || event.key === 'ArrowRight' ? (index + 1) % items.length
        : event.key === 'ArrowUp' || event.key === 'ArrowLeft' ? (index + items.length - 1) % items.length
        : event.key === 'Home' ? 0
        : event.key === 'End' ? items.length - 1
        : null;
      if (next === null) return;
      event.preventDefault();
      selectDemo(items[next]);
      items[next].focus();
    });
  }

  for (const tab of modeTabs) {
    tab.addEventListener('click', () => setMode(tab.dataset.consoleMode));
  }

  if (restartBtn && view) {
    restartBtn.addEventListener('click', () => {
      restartBtn.disabled = true;
      view.restart();
    });
    view.addEventListener('ready', () => { restartBtn.disabled = false; });
    view.addEventListener('error', () => { restartBtn.disabled = false; });
  }
}
