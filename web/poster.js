// The poster header is a field of block-drawing characters, every cell a
// slightly different shade of the poster colour. At the bottom the field
// breaks into a jagged staircase; below it the page shows through, with light
// (░) and medium (▒) shade characters scattered around the boundary.
//
// The colour drifts: strawberry, then taro, then pale yellow, two minutes a
// leg, and the page's --poster / --accent / --hover follow it. Each cell of
// the poster also brightens and settles on its own clock, so the field
// glistens.

const CELL_W = 12;
const CELL_H = 24;

// Deterministic hash of a cell position, so resizing adds or removes cells
// instead of reshuffling the whole field.
function hash(x, y, salt = 0) {
  let n = Math.imul(x | 0, 374761393) + Math.imul(y | 0, 668265263) + Math.imul(salt | 0, 1442695041);
  n = Math.imul(n ^ (n >>> 13), 1274126177);
  return ((n ^ (n >>> 16)) >>> 0) / 4294967296;
}

function parseHex(value) {
  const match = /^#?([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec((value || '').trim());
  return match ? [1, 2, 3].map(index => parseInt(match[index], 16)) : null;
}

function toHsl([r, g, b]) {
  r /= 255; g /= 255; b /= 255;
  const max = Math.max(r, g, b), min = Math.min(r, g, b), delta = max - min;
  let hue = 0;
  if (delta) {
    if (max === r) hue = ((g - b) / delta) % 6;
    else if (max === g) hue = (b - r) / delta + 2;
    else hue = (r - g) / delta + 4;
    hue *= 60;
    if (hue < 0) hue += 360;
  }
  const light = (max + min) / 2;
  const sat = delta ? delta / (1 - Math.abs(2 * light - 1)) : 0;
  return [hue, sat * 100, light * 100];
}

function shade([hue, sat, light], col, row, glow = 0) {
  const h = hue + (hash(col, row, 1) - .5) * 3 + glow * 6;
  const s = Math.min(100, Math.max(0, sat + (hash(col, row, 2) - .5) * 5));
  const l = Math.min(92, light + (hash(col, row, 3) - .5) * 10 + glow * 18);
  return `hsl(${h.toFixed(1)},${s.toFixed(1)}%,${l.toFixed(1)}%)`;
}

const css = ([hue, sat, light]) => `hsl(${hue.toFixed(1)},${sat.toFixed(1)}%,${light.toFixed(1)}%)`;

const LEG = 120000; // ms from one colour to the next
const STOPS = [
  {poster: '#f56f8e', accent: '#b82a4e', hover: '#ff9db3'}, // strawberry
  {poster: '#b08fe0', accent: '#6b3fa8', hover: '#cdb6f2'}, // taro
  {poster: '#f3d77a', accent: '#8a6a00', hover: '#faeab0'}, // pale yellow
].map(stop => Object.fromEntries(Object.entries(stop).map(([key, hex]) => [key, toHsl(parseHex(hex))])));

// The palette at a moment in time. Hue takes the short way round the wheel,
// eased so the colour lingers near each stop.
function paletteAt(time) {
  const at = time / LEG;
  const from = STOPS[Math.floor(at) % STOPS.length];
  const to = STOPS[(Math.floor(at) + 1) % STOPS.length];
  let t = at % 1;
  t = t * t * (3 - 2 * t);
  const mix = key => {
    const [h0, s0, l0] = from[key], [h1, s1, l1] = to[key];
    const turn = ((h1 - h0 + 540) % 360) - 180;
    return [(h0 + turn * t + 360) % 360, s0 + (s1 - s0) * t, l0 + (l1 - l0) * t];
  };
  return {poster: mix('poster'), accent: mix('accent'), hover: mix('hover')};
}

const still = matchMedia('(prefers-reduced-motion: reduce)').matches;
const fields = [];
let palette = paletteAt(0);

// How bright a cell is right now (0..1): mostly dark, with a short swell once
// per cycle. Period, phase and strength are the cell's own.
function glisten(col, row, time) {
  const wave = Math.sin(time / (2500 + hash(col, row, 71) * 5000) * 6.283 + hash(col, row, 72) * 6.283);
  return wave > 0 ? wave ** 6 * (.25 + hash(col, row, 73) * .45) : 0;
}

function mount(element) {
  const canvas = document.createElement('canvas');
  canvas.className = 'block-field';
  canvas.setAttribute('aria-hidden', 'true');
  element.insertBefore(canvas, element.firstChild);

  const ctx = canvas.getContext('2d');
  const edge = element.querySelector(':scope > .poster-edge');

  function paint() {
    const width = element.clientWidth;
    const height = element.clientHeight;
    const dpr = Math.min(window.devicePixelRatio || 1, 3);
    canvas.width = Math.round(width * dpr);
    canvas.height = Math.round(height * dpr);
    if (!width || !height) return;

    const paper = getComputedStyle(document.documentElement).getPropertyValue('--paper').trim();

    const columns = Math.ceil(width / CELL_W);
    const rows = Math.ceil(height / CELL_H);

    // One staircase step per 24px, snapped to whole cells: the field climbs
    // and drops a cell or two at a time, leaving V shapes behind.
    const maxDrop = edge ? Math.max(2, Math.round(edge.offsetHeight / CELL_H) - 1) : 0;
    const drops = [];
    let drop = 2;
    for (let col = 0; col < columns; col += 2) {
      drop = edge ? Math.max(1, Math.min(maxDrop, drop + Math.round((hash(col, 2, 57) - .5) * 4))) : 0;
      drops.push(drop, drop);
    }

    // ░ ▒ ▓ drawn the way a terminal font does: every pattern sits on the same
    // grid of DOT-sized pixels, anchored at the cell origin, so neighbouring
    // cells tile seamlessly whatever their shade. ░ is a staggered dot lattice on
    // odd rows, ▓ the same lattice as holes on even rows, ▒ a checker: every
    // shade reaches all four edges of the cell the same way.
    const DOT = 2;
    const pattern = [
      (i, j) => j % 2 === 1 && (i + (j >> 1)) % 2 === 0,
      (i, j) => (i + j) % 2 === 0,
      (i, j) => !(j % 2 === 0 && (i + (j >> 1)) % 2 === 0),
    ];
    const shadeCell = (level, left, top, color) => {
      ctx.fillStyle = color;
      for (let j = 0; j < CELL_H / DOT; j++) for (let i = 0; i < CELL_W / DOT; i++) {
        if (pattern[level](i, j)) ctx.fillRect(left + i * DOT, top + j * DOT, DOT, DOT);
      }
    };

    // One cell in the current poster colour, brightened by glow (0..1).
    drawCell = (col, row, glow = 0) => {
      const left = col * CELL_W;
      const top = row * CELL_H;
      const line = rows - drops[col];
      ctx.clearRect(left, top, CELL_W, CELL_H);
      if (row >= line) {
        // Just below the ragged edge: a few stray ░ / ▒ left over from the
        // field, never in the last row where they would hang off the poster.
        if (edge && row === line && row < rows - 1 && hash(col, row, 63) < .5) {
          shadeCell(hash(col, row, 64) < .3 ? 1 : 0, left, top, shade(palette.poster, col, row, glow));
        }
        return;
      }
      // Toward the edge the solid blocks thin out: █ -> ▓ -> ▒ -> ░.
      const depth = line - row;
      const level = edge ? depth - 1 + (hash(col, row, 61) < .35 ? 1 : 0) - (hash(col, row, 62) < .25 ? 1 : 0) : 3;
      if (level < 3) {
        ctx.fillStyle = paper;
        ctx.fillRect(left, top, CELL_W, CELL_H);
        shadeCell(Math.max(0, level), left, top, shade(palette.poster, col, row, glow));
        return;
      }
      ctx.fillStyle = css(palette.poster);
      ctx.fillRect(left, top, CELL_W, CELL_H);
      ctx.fillStyle = shade(palette.poster, col, row, glow);
      const shape = hash(col, row, 7);
      if (shape < .05) ctx.fillRect(left, top, CELL_W, CELL_H / 2);
      else if (shape < .1) ctx.fillRect(left, top + CELL_H / 2, CELL_W, CELL_H / 2);
      else if (shape < .13) ctx.fillRect(left, top, CELL_W / 2, CELL_H);
      else if (shape < .16) ctx.fillRect(left + CELL_W / 2, top, CELL_W / 2, CELL_H);
      else ctx.fillRect(left, top, CELL_W, CELL_H);
    };
    grid = {columns, rows};
    scale = dpr;
    draw(still ? 0 : performance.now());
  }

  let drawCell = null, grid = null, scale = 1;
  // Only the poster glistens; the sticky nav just follows the colour.
  const lively = !!edge && !still;

  function draw(time) {
    if (!drawCell) return;
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    for (let col = 0; col < grid.columns; col++) {
      for (let row = 0; row < grid.rows; row++) drawCell(col, row, lively ? glisten(col, row, time) : 0);
    }
  }

  const field = {draw, lively, visible: true};
  fields.push(field);
  new IntersectionObserver(([entry]) => { field.visible = entry.isIntersecting; }).observe(element);
  new ResizeObserver(paint).observe(element);
  paint();
}

for (const element of document.querySelectorAll('.poster, .site-nav')) mount(element);

// One clock for everything. The poster redraws at about 30fps while it is on
// screen; the CSS colours and the nav follow four times a second, which is
// finer than the drift can show.
const themeColor = document.querySelector('meta[name="theme-color"]');
function publish() {
  const root = document.documentElement.style;
  root.setProperty('--poster', css(palette.poster));
  root.setProperty('--accent', css(palette.accent));
  root.setProperty('--hover', css(palette.hover));
  // Safari paints the overscroll area behind the page in the theme colour.
  themeColor?.setAttribute('content', css(palette.poster));
}

let frameAt = 0, publishedAt = -Infinity;
function tick(time) {
  requestAnimationFrame(tick);
  if (time - frameAt < 33) return;
  frameAt = time;
  palette = paletteAt(time);
  const slow = time - publishedAt >= 250;
  if (slow) {
    publishedAt = time;
    publish();
  }
  for (const field of fields) {
    if (field.lively ? field.visible : slow) field.draw(time);
  }
}
if (!still) requestAnimationFrame(tick);
