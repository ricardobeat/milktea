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
const header = document.querySelector('.site-nav, .atlas-nav');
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

// Proposal A: Interactive Layout Tree Explorer ([data-tree-explorer]).
for (const explorer of document.querySelectorAll('[data-tree-explorer]')) {
  const nodes = [...explorer.querySelectorAll('[data-node-lines]')];
  const lines = [...explorer.querySelectorAll('[data-line]')];
  const titleEl = explorer.querySelector('#tree-explain-title');
  const bodyEl = explorer.querySelector('#tree-explain-body');

  function selectNode(node) {
    for (const item of nodes) {
      const active = item === node;
      item.setAttribute('aria-selected', String(active));
      item.tabIndex = active ? 0 : -1;
    }
    const activeLines = new Set((node.dataset.nodeLines || '').split(','));
    for (const line of lines) {
      line.classList.toggle('is-active', activeLines.has(line.dataset.line));
    }
    if (titleEl) titleEl.textContent = node.dataset.nodeTitle || '';
    if (bodyEl) bodyEl.textContent = node.dataset.nodeBody || '';
  }

  for (const [index, node] of nodes.entries()) {
    node.addEventListener('click', () => selectNode(node));
    node.addEventListener('mouseenter', () => selectNode(node));
    node.addEventListener('keydown', (event) => {
      const next = event.key === 'ArrowDown' ? (index + 1) % nodes.length
        : event.key === 'ArrowUp' ? (index + nodes.length - 1) % nodes.length
        : null;
      if (next === null) return;
      event.preventDefault();
      selectNode(nodes[next]);
      nodes[next].focus();
    });
  }
}

// Proposal A: Interactive Tween & Spring Motion Curve Lab ([data-motion-lab]).
const motionLab = document.querySelector('[data-motion-lab]');
if (motionLab) {
  const canvas = motionLab.querySelector('#motion-canvas');
  const ctx = canvas?.getContext('2d');
  const tabs = [...motionLab.querySelectorAll('[data-curve]')];
  const replayBtn = motionLab.querySelector('#motion-replay');
  const snippetEl = motionLab.querySelector('#motion-snippet');
  const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;

  const SNIPPETS = {
    tween: `<pre><code><span class="tok-cm">// Fixed-duration easing for panels and fades</span>
self.anim = milktea::<span class="tok-fn">tween</span>(<span class="tok-num">0</span>, <span class="tok-num">180</span>, EASE_OUT_CUBIC);
self.anim.<span class="tok-fn">update</span>(<span class="tok-num">1</span>); <span class="tok-cm">// paces frames for 180ms</span></code></pre>`,
    critical: `<pre><code><span class="tok-cm">// Critically damped spring: zero overshoot</span>
self.light_x = milktea::<span class="tok-fn">spring</span>(<span class="tok-num">0</span>, milktea::<span class="tok-fn">spring_feel</span>(<span class="tok-num">500</span>));
self.light_x.<span class="tok-fn">update</span>(msg.mouse.col);</code></pre>`,
    bouncy: `<pre><code><span class="tok-cm">// Under-damped spring: snappy controlled bounce</span>
self.radius = milktea::<span class="tok-fn">spring</span>(<span class="tok-num">34</span>, milktea::<span class="tok-fn">spring_feel</span>(<span class="tok-num">650</span>, <span class="tok-num">0.2</span>));
self.radius.<span class="tok-fn">update</span>(target_radius);</code></pre>`,
  };

  // Sample curve values at normalized time u in [0, 1] (representing 0..650ms).
  function sampleCurve(kind, u) {
    if (kind === 'tween') {
      const t = Math.min(1, u / 0.42);
      return 1 - Math.pow(1 - t, 3);
    }
    if (kind === 'critical') {
      const w = 12.5;
      return 1 - (1 + w * u) * Math.exp(-w * u);
    }
    // Under-damped bouncy spring
    const zeta = 0.34;
    const wn = 15.0;
    const wd = wn * Math.sqrt(1 - zeta * zeta);
    return 1 - Math.exp(-zeta * wn * u) * (Math.cos(wd * u) + (zeta / Math.sqrt(1 - zeta * zeta)) * Math.sin(wd * u));
  }

  let currentCurve = 'tween';
  let startAt = performance.now();
  let rafId = 0;

  function drawLab(now) {
    if (!ctx || !canvas) return;
    const dpr = Math.min(window.devicePixelRatio || 1, 2);
    const w = canvas.clientWidth || 520;
    const h = canvas.clientHeight || 170;
    if (canvas.width !== Math.round(w * dpr) || canvas.height !== Math.round(h * dpr)) {
      canvas.width = Math.round(w * dpr);
      canvas.height = Math.round(h * dpr);
    }
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    const padX = 24;
    const baseY = h - 30;
    const targetY = 48;
    const plotW = w - padX * 2 - 44;

    // Target and baseline hairlines
    ctx.strokeStyle = 'rgba(212, 223, 173, 0.16)';
    ctx.lineWidth = 1;
    ctx.setLineDash([4, 4]);
    ctx.beginPath();
    ctx.moveTo(padX, targetY);
    ctx.lineTo(padX + plotW, targetY);
    ctx.moveTo(padX, baseY);
    ctx.lineTo(padX + plotW, baseY);
    ctx.stroke();
    ctx.setLineDash([]);

    // Full curve path
    ctx.strokeStyle = 'rgba(245, 111, 142, 0.32)';
    ctx.lineWidth = 2;
    ctx.beginPath();
    for (let i = 0; i <= 120; i++) {
      const u = i / 120;
      const x = padX + u * plotW;
      const y = baseY - sampleCurve(currentCurve, u) * (baseY - targetY);
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    }
    ctx.stroke();

    const progress = reduced ? 1 : Math.min(1, (now - startAt) / 900);

    // Active traced path
    ctx.strokeStyle = '#f56f8e';
    ctx.lineWidth = 2.5;
    ctx.beginPath();
    const steps = Math.max(1, Math.round(progress * 120));
    for (let i = 0; i <= steps; i++) {
      const u = i / 120;
      const x = padX + u * plotW;
      const y = baseY - sampleCurve(currentCurve, u) * (baseY - targetY);
      if (i === 0) ctx.moveTo(x, y);
      else ctx.lineTo(x, y);
    }
    ctx.stroke();

    // Moving point + vertical slider puck on the right
    const val = sampleCurve(currentCurve, progress);
    const px = padX + progress * plotW;
    const py = baseY - val * (baseY - targetY);
    ctx.fillStyle = '#d4dfad';
    ctx.beginPath();
    ctx.arc(px, py, 5, 0, Math.PI * 2);
    ctx.fill();

    // Right-side live puck track showing vertical travel
    const trackX = padX + plotW + 24;
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.16)';
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(trackX, targetY);
    ctx.lineTo(trackX, baseY);
    ctx.stroke();

    ctx.fillStyle = '#f56f8e';
    ctx.beginPath();
    ctx.arc(trackX, py, 7, 0, Math.PI * 2);
    ctx.fill();

    if (progress < 1) {
      rafId = requestAnimationFrame(drawLab);
    }
  }

  function trigger(kind, instant = false) {
    if (kind) currentCurve = kind;
    if (snippetEl && SNIPPETS[currentCurve]) snippetEl.innerHTML = SNIPPETS[currentCurve];
    cancelAnimationFrame(rafId);
    startAt = performance.now();
    if (instant || reduced) {
      drawLab(startAt + 900);
    } else {
      drawLab(startAt);
      rafId = requestAnimationFrame(drawLab);
    }
  }

  for (const tab of tabs) {
    tab.addEventListener('click', () => {
      for (const item of tabs) {
        const active = item === tab;
        item.setAttribute('aria-selected', String(active));
        item.tabIndex = active ? 0 : -1;
      }
      trigger(tab.dataset.curve);
    });
  }
  replayBtn?.addEventListener('click', () => trigger());
  trigger('tween', true);
}

// Proposal B: Engine Atlas Studio ([data-atlas]).
for (const atlas of document.querySelectorAll('[data-atlas]')) {
  const items = [...atlas.querySelectorAll('[data-demo-src]')];
  const view = atlas.querySelector('#atlas-view');
  const titleEl = atlas.querySelector('#atlas-title');
  const sizeEl = atlas.querySelector('#atlas-size');
  const explainEl = atlas.querySelector('#atlas-explain');
  const snippetEl = atlas.querySelector('#atlas-snippet');
  const hintEl = atlas.querySelector('#atlas-hint');
  const factsEl = atlas.querySelector('#atlas-facts');
  const repoEl = atlas.querySelector('#atlas-repo');
  const restartBtn = atlas.querySelector('#atlas-restart');

  function selectFeature(btn) {
    for (const item of items) {
      const active = item === btn;
      item.setAttribute('aria-selected', String(active));
      item.tabIndex = active ? 0 : -1;
    }

    const d = btn.dataset;
    if (titleEl) titleEl.textContent = d.demoTitle || '';
    if (sizeEl) sizeEl.textContent = d.demoSize || '';
    if (explainEl) explainEl.textContent = d.demoExplain || '';
    if (hintEl) hintEl.textContent = d.demoHint || '';
    if (factsEl) factsEl.textContent = d.demoFacts || '';
    if (repoEl && d.demoRepo) repoEl.href = d.demoRepo;

    if (snippetEl && d.demoTpl) {
      const tpl = document.getElementById(d.demoTpl);
      if (tpl) snippetEl.innerHTML = tpl.innerHTML;
    }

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
      if (d.demoCols && d.demoRows) {
        view.style.aspectRatio = `${Number(d.demoCols)} / ${Number(d.demoRows) * 2}`;
      }
      view.setAttribute('src', d.demoSrc);
    }
  }

  for (const [index, btn] of items.entries()) {
    btn.addEventListener('click', () => selectFeature(btn));
    btn.addEventListener('keydown', (event) => {
      const next = event.key === 'ArrowDown' || event.key === 'ArrowRight' ? (index + 1) % items.length
        : event.key === 'ArrowUp' || event.key === 'ArrowLeft' ? (index + items.length - 1) % items.length
        : event.key === 'Home' ? 0
        : event.key === 'End' ? items.length - 1
        : null;
      if (next === null) return;
      event.preventDefault();
      selectFeature(items[next]);
      items[next].focus();
    });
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

// Proposal B: Interactive 4-stage Frame Pipeline ([data-pipeline]).
for (const pipe of document.querySelectorAll('[data-pipeline]')) {
  const steps = [...pipe.querySelectorAll('[data-stage-title]')];
  const titleEl = pipe.querySelector('#pipe-title');
  const bodyEl = pipe.querySelector('#pipe-body');
  const noteEl = pipe.querySelector('#pipe-note');

  function selectStage(step) {
    for (const s of steps) {
      const active = s === step;
      s.setAttribute('aria-selected', String(active));
      s.tabIndex = active ? 0 : -1;
    }
    if (titleEl) titleEl.textContent = step.dataset.stageTitle || '';
    if (bodyEl) bodyEl.textContent = step.dataset.stageBody || '';
    if (noteEl) noteEl.textContent = step.dataset.stageNote || '';
  }

  for (const [index, step] of steps.entries()) {
    step.addEventListener('click', () => selectStage(step));
    step.addEventListener('keydown', (event) => {
      const next = event.key === 'ArrowRight' ? (index + 1) % steps.length
        : event.key === 'ArrowLeft' ? (index + steps.length - 1) % steps.length
        : null;
      if (next === null) return;
      event.preventDefault();
      selectStage(steps[next]);
      steps[next].focus();
    });
  }
}
