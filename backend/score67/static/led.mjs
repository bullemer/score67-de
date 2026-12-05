// LED preview: draws a game exactly as a Score67 LED panel (64 × 32 pixels)
// would, from the compact feed (docs/DISPLAY-API.md). Layout and bitmap
// fonts here are the reference for the ESP32 firmware (docs/DISPLAY-FIRMWARE.md):
//   top    y 1–5    home / guest short names (3×5), possession arrow, red cards
//   middle y 8–21   score in 10×14 digits (8×14 from 100 points), colon
//   bottom y 24–30  clock in 5×7 digits; period (left) and team fouls (right) in 3×5
import { POLONIA } from './polonia.mjs';
import { BRAMFELDER } from './bramfelder.mjs';
export const WIDTH = 64, HEIGHT = 32;

// 3×5 font: five rows of three bits (MSB = left).
export const SMALL = {
  '0': [7, 5, 5, 5, 7], '1': [2, 6, 2, 2, 7], '2': [7, 1, 7, 4, 7], '3': [7, 1, 7, 1, 7], '4': [5, 5, 7, 1, 1],
  '5': [7, 4, 7, 1, 7], '6': [7, 4, 7, 5, 7], '7': [7, 1, 2, 2, 2], '8': [7, 5, 7, 5, 7], '9': [7, 5, 7, 1, 7],
  A: [2, 5, 7, 5, 5], B: [6, 5, 6, 5, 6], C: [3, 4, 4, 4, 3], D: [6, 5, 5, 5, 6], E: [7, 4, 6, 4, 7],
  F: [7, 4, 6, 4, 4], G: [3, 4, 5, 5, 3], H: [5, 5, 7, 5, 5], I: [7, 2, 2, 2, 7], J: [1, 1, 1, 5, 2],
  K: [5, 5, 6, 5, 5], L: [4, 4, 4, 4, 7], M: [5, 7, 7, 5, 5], N: [6, 5, 5, 5, 5], O: [2, 5, 5, 5, 2],
  P: [6, 5, 6, 4, 4], Q: [2, 5, 5, 6, 3], R: [6, 5, 6, 5, 5], S: [3, 4, 2, 1, 6], T: [7, 2, 2, 2, 2],
  U: [5, 5, 5, 5, 7], V: [5, 5, 5, 5, 2], W: [5, 5, 7, 7, 5], X: [5, 5, 2, 5, 5], Y: [5, 5, 2, 2, 2],
  Z: [7, 1, 2, 4, 7], '/': [1, 1, 2, 4, 4], ':': [0, 2, 0, 2, 0], '-': [0, 0, 7, 0, 0], '.': [0, 0, 0, 0, 2],
  '<': [1, 2, 4, 2, 1], '>': [4, 2, 1, 2, 4], '+': [0, 2, 7, 2, 0], ' ': [0, 0, 0, 0, 0],
  '!': [2, 2, 2, 0, 2], '?': [6, 1, 2, 0, 2], ',': [0, 0, 0, 2, 4], "'": [2, 2, 0, 0, 0], '=': [0, 7, 0, 7, 0],
  '#': [5, 7, 5, 7, 5], '(': [1, 2, 2, 2, 1], ')': [4, 2, 2, 2, 4], '*': [5, 2, 7, 2, 5],
};
// 5×7 digits (clock), and 4×7 digits for the narrow score font; doubled for the score.
export const CLOCK = {
  '0': [14, 17, 19, 21, 25, 17, 14], '1': [4, 12, 4, 4, 4, 4, 14], '2': [14, 17, 1, 2, 4, 8, 31],
  '3': [31, 2, 4, 2, 1, 17, 14], '4': [2, 6, 10, 18, 31, 2, 2], '5': [31, 16, 30, 1, 1, 17, 14],
  '6': [6, 8, 16, 30, 17, 17, 14], '7': [31, 1, 2, 4, 8, 8, 8], '8': [14, 17, 17, 14, 17, 17, 14],
  '9': [14, 17, 17, 15, 1, 2, 12],
};
export const NARROW = {
  '0': [6, 9, 9, 9, 9, 9, 6], '1': [2, 6, 2, 2, 2, 2, 7], '2': [6, 9, 1, 2, 4, 8, 15], '3': [15, 1, 2, 1, 1, 9, 6],
  '4': [2, 6, 10, 10, 15, 2, 2], '5': [15, 8, 14, 1, 1, 9, 6], '6': [6, 8, 8, 14, 9, 9, 6], '7': [15, 1, 2, 2, 4, 4, 4],
  '8': [6, 9, 9, 6, 9, 9, 6], '9': [6, 9, 9, 7, 1, 1, 6],
};
// 12×12 message icons; letters are colours (ICON_COLORS), '.' is off.
export const ICONS = {
  heart: [
    '............', '..rr....rr..', '.rrrr..rrrr.', 'rrwrrrrrrrrr', 'rwrrrrrrrrrr', 'rrrrrrrrrrrr',
    '.rrrrrrrrrr.', '..rrrrrrrr..', '...rrrrrr...', '....rrrr....', '.....rr.....', '............'],
  star: [
    '.....yy.....', '.....yy.....', '....yyyy....', '....yyyy....', 'yyyyyyyyyyyy', '.yyyyyyyyyy.',
    '..yyyyyyyy..', '...yyyyyy...', '..yyyyyyyy..', '..yyy..yyy..', '.yyy....yyy.', '.yy......yy.'],
  basketball: [
    '....oono....', '..onoonoon..', '.onooonooon.', '.onooonooon.', 'oonooonooono', 'nnnnnnnnnnnn',
    'oonooonooono', 'oonooonooono', '.onooonooon.', '.onooonooon.', '..onoonoon..', '....oono....'],
  football: [
    '....wddw....', '..wwwddwww..', '.wwwwwwwwww.', '.wwwwwwwwww.', 'wwwwwddwwwww', 'dwwwddddwwwd',
    'dwwwddddwwwd', 'wwwwwddwwwww', '.wwwwwwwwww.', '.wwwwwwwwww.', '..ddwwwwdd..', '....wwww....'],
  trophy: [
    '.yyyyyyyyyy.', 'y.yyyyyyyy.y', 'y.yyyyyyyy.y', 'y.yyyyyyyy.y', '.yyyyyyyyyy.', '...yyyyyy...',
    '....yyyy....', '.....yy.....', '.....yy.....', '....yyyy....', '...oooooo...', '...oooooo...'],
  flame: [
    '.....r......', '....rr......', '....rrr.....', '...rrrr..r..', '...rrorr.rr.', '..rrroorrrr.',
    '.rrrooorrrr.', '.rroooyoorr.', '.rrooyyyorr.', '.rooyyyyoor.', '..roowyyor..', '...rrooor...'],
};
// n and d are dim: seams and patches stay visible without holes in the shape.
export const ICON_COLORS = {r: '#ef4444', o: '#f97316', y: '#facc15', w: '#ffffff', g: '#22c55e', b: '#3b82f6', n: '#5a1e06', d: '#555b66'};
export const COLORS = {score: '#ffa31a', running: '#34d399', stopped: '#facc15', text: '#e5e7eb', dim: '#9ca3af', red: '#ef4444'};

const rgb = hex => {
  const n = parseInt((hex || '#ffffff').slice(1), 16);
  return [(n >> 16) & 255, (n >> 8) & 255, n & 255];
};
// LEDs cannot show dark colours: team colours too dark to read become white.
function readable(hex) {
  // An LED shows any saturated colour; only near-black (all channels low) disappears.
  const [r, g, b] = rgb(hex);
  return Math.max(r, g, b) < 90 ? '#ffffff' : hex;
}

export class Frame {
  // 64 × 32 unless a table is drawn for a larger panel (64 × 64, 128 × 64).
  constructor(width = WIDTH, height = HEIGHT) {
    this.width = width; this.height = height;
    this.pixels = new Array(width * height).fill(null);
  }
  set(x, y, color) { if (x >= 0 && x < this.width && y >= 0 && y < this.height) this.pixels[y * this.width + x] = color; }
  glyph(rows, width, x, y, color, scale = 1) {
    rows.forEach((bits, row) => {
      for (let col = 0; col < width; col++) {
        if (bits & (1 << (width - 1 - col))) {
          for (let dy = 0; dy < scale; dy++) for (let dx = 0; dx < scale; dx++) this.set(x + col * scale + dx, y + row * scale + dy, color);
        }
      }
    });
  }
  // 3×5 text; returns the width drawn.
  text(value, x, y, color) {
    let cx = x;
    for (const ch of String(value).toUpperCase().replaceAll('Ä', 'A').replaceAll('Ö', 'O').replaceAll('Ü', 'U')) {
      this.glyph(SMALL[ch] || SMALL[' '], 3, cx, y, color);
      cx += 4;
    }
    return Math.max(0, cx - x - 1);
  }
  // 3×5 text doubled (6×10, 8 px per character); colour may be a function of the index.
  big(value, x, y, color) {
    [...String(value)].forEach((ch, i) => {
      this.glyph(SMALL[ch] || SMALL[' '], 3, x + i * 8, y, typeof color === 'function' ? color(i) : color, 2);
    });
  }
  // A multi-colour icon (rows of letters, '.' = off), optionally scaled.
  icon(name, x, y, scale = 1) {
    (ICONS[name] || []).forEach((row, ry) => [...row].forEach((ch, rx) => {
      const color = ICON_COLORS[ch];
      if (!color) return;
      for (let dy = 0; dy < scale; dy++) for (let dx = 0; dx < scale; dx++) this.set(x + rx * scale + dx, y + ry * scale + dy, color);
    }));
  }
}

export const textWidth = value => Math.max(0, String(value).length * 4 - 1);

function clockText(ms, down) {
  if (down && ms < 60000) return `${Math.floor(ms / 1000)}.${Math.floor((ms % 1000) / 100)}`;
  const seconds = Math.floor(ms / 1000);
  return `${String(Math.floor(seconds / 60)).padStart(2, '0')}:${String(seconds % 60).padStart(2, '0')}`;
}

const clockWidth = value => [...value].reduce((w, ch) => w + (/\d/.test(ch) ? 6 : 2), -1);

// Returns the left edge; `on` false draws nothing (blinking), same position.
function drawClock(frame, value, y, color, on = true) {
  // 5×7 digits, 1 px apart; colon and dot are 1 px wide.
  const left = Math.round((WIDTH - clockWidth(value)) / 2);
  let x = left;
  for (const ch of value) {
    if (!on) break;
    if (/\d/.test(ch)) { frame.glyph(CLOCK[ch], 5, x, y, color); x += 6; }
    else if (ch === ':') { frame.set(x, y + 2, color); frame.set(x, y + 4, color); x += 2; }
    else { frame.set(x, y + 6, color); x += 2; }
  }
  return left;
}

// Shot clock: whole seconds, tenths below 5 s, "0" at the end.
export function shotText(ms, tenths = true) {
  if (ms <= 0) return '0';
  if (tenths && ms < 5000) return `${Math.floor(ms / 1000)}.${Math.floor((ms % 1000) / 100)}`;
  return String(Math.floor(ms / 1000));
}

// The shot clock as shown `sinceMs` after the feed, or null (none, hidden,
// not basketball). It counts down like the game clock and stops at 0, where it
// blinks for 3 s (the panel has no buzzer); a clock stopped at 0 stays lit.
function shotShown(feed, sinceMs, tenths = true) {
  const s = feed.shot;
  if (!s || !s.visible || feed.sport !== 'basketball' || feed.phase === 'finished') return null;
  const ms = s.running ? Math.max(0, (s.ms || 0) - sinceMs) : Math.max(0, s.ms || 0);
  const over = s.running ? sinceMs - (s.ms || 0) : -1;
  const on = !(s.running && over >= 0 && over < 3000 && Math.floor(over / 250) % 2 === 1);
  const text = shotText(ms, tenths);
  return {text, on, width: clockWidth(text)};
}

function drawScore(frame, value, rightEdge, leftStart, narrow) {
  const digits = String(value), w = narrow ? 8 : 10, gap = narrow ? 1 : 2, font = narrow ? NARROW : CLOCK;
  const width = digits.length * w + (digits.length - 1) * gap;
  let x = rightEdge !== null ? rightEdge - width + 1 : leftStart;
  for (const ch of digits) { frame.glyph(font[ch], narrow ? 4 : 5, x, 8, COLORS.score, 2); x += w + gap; }
}

// 3×5 text doubled like Frame.big, spelled as the panel font has it.
function bigText(frame, value, x, y, color) {
  frame.big(String(value).toUpperCase().replaceAll('Ä', 'A').replaceAll('Ö', 'O').replaceAll('Ü', 'U'), x, y, color);
}
const bigWidth = value => [...String(value)].length * 8 - 2;

// A game on a 64 px high board (64×64, 128×64): names and clock doubled, the
// score in 3× or 2× digits. Port of the firmware's own layout (render.cpp).
//   y 3–12 names (shot clock between them), 15 possession, 17/20 score,
//   46 period / team fouls, 52 clock (50 ENDE).
function renderTall(frame, feed, sinceMs, lang) {
  const w = frame.width, half = Math.floor(w / 2);
  const home = feed.home || {}, guest = feed.guest || {};
  bigText(frame, home.short || '', 1, 3, readable(home.color));
  bigText(frame, guest.short || '', w - 1 - bigWidth(guest.short || ''), 3, readable(guest.color));
  for (let i = 0; i < Math.min(home.red_cards || 0, 3); i++) for (let y = 16; y < 20; y++) frame.set(2 + i * 3, y, COLORS.red);
  for (let i = 0; i < Math.min(guest.red_cards || 0, 3); i++) for (let y = 16; y < 20; y++) frame.set(w - 3 - i * 3, y, COLORS.red);
  // Shot clock: doubled red digits between the names; tenths only where they fit (128 wide).
  const shot = shotShown(feed, sinceMs, w >= 128);
  if (shot && shot.on) bigText(frame, shot.text, Math.trunc((w - bigWidth(shot.text)) / 2), 3, COLORS.red);
  if (feed.possession === 'home') frame.text('<', half - 6, 15, COLORS.text);
  if (feed.possession === 'away') frame.text('>', half + 2, 15, COLORS.text);
  const hs = home.score || 0, gs = guest.score || 0;
  const narrow = hs >= 100 || gs >= 100, single = hs < 10 && gs < 10;
  const sx = single ? 3 : 2, sy = single ? 4 : 3, top = single ? 17 : 20;
  const score = (value, left) => {
    const digits = String(value), cols = narrow ? 4 : 5, digitWidth = cols * sx, gap = 2;
    const width = digits.length * digitWidth + (digits.length - 1) * gap;
    let x = left ? half - 4 - width : half + 4;
    for (const ch of digits) {
      const rows = (narrow ? NARROW : CLOCK)[ch];
      rows.forEach((bits, row) => {
        for (let col = 0; col < cols; col++) {
          if (!(bits & (1 << (cols - 1 - col)))) continue;
          for (let dy = 0; dy < sy; dy++) for (let dx = 0; dx < sx; dx++) frame.set(x + col * sx + dx, top + row * sy + dy, COLORS.score);
        }
      });
      x += digitWidth + gap;
    }
  };
  score(hs, true); score(gs, false);
  for (let dot = 0; dot < 2; dot++) for (let dy = 0; dy < 2; dy++) for (let dx = 0; dx < 2; dx++) frame.set(half - 1 + dx, top + 7 + dot * 9 + dy, COLORS.score);
  const finished = feed.phase === 'finished', clock = feed.clock || {};
  if (clock.visible) {
    let ms = clock.ms;
    if (clock.running) ms = clock.direction === 'down' ? Math.max(0, ms - sinceMs) : ms + sinceMs;
    const value = clockText(ms, clock.direction === 'down');
    bigText(frame, value, Math.trunc((w - bigWidth(value)) / 2), 52, clock.running ? COLORS.running : COLORS.stopped);
  } else if (finished) {
    const word = lang === 'de' ? 'ENDE' : 'FINAL';
    bigText(frame, word, Math.trunc((w - bigWidth(word)) / 2), 50, COLORS.stopped);
  }
  if (feed.period && !finished) frame.text(feed.period, 1, 46, COLORS.dim);
  if (home.fouls != null && guest.fouls != null) {
    const fouls = `${home.fouls}-${guest.fouls}`;
    frame.text(fouls, w - 1 - textWidth(fouls), 46, COLORS.dim);
  }
  if (feed.identify && Math.floor(sinceMs / 400) % 2 === 0) {
    for (let x = 0; x < w; x++) { frame.set(x, 0, COLORS.text); frame.set(x, 63, COLORS.text); }
    for (let y = 0; y < 64; y++) { frame.set(0, y, COLORS.text); frame.set(w - 1, y, COLORS.text); }
  }
}

/** The panel image for a compact-feed message at local time `now` (ms since it arrived).
 * width/height: the panel; only a table message uses more than 64 × 32. */
export function render(feed, sinceMs = 0, {lang = 'de', width = WIDTH, height = HEIGHT} = {}) {
  if (feed && feed.mode === 'game' && feed.msg?.kind === 'table' && sinceMs < (feed.msg.ms ?? 0)) {
    const frame = new Frame(width, height);
    renderTable(frame, feed.msg, sinceMs);
    return frame;
  }
  if (feed && feed.mode === 'game' && height === 64 && width >= 64 && !(feed.msg && sinceMs < (feed.msg.ms ?? 0))) {
    const frame = new Frame(width, height);
    renderTall(frame, feed, sinceMs, lang);
    return frame;
  }
  const frame = new Frame();
  if (!feed) return frame;
  if (feed.mode === 'game' && feed.msg && sinceMs < (feed.msg.ms ?? 0)) {
    renderMessage(frame, feed.msg, sinceMs);
    return frame;
  }
  if (feed.mode !== 'game') {
    // Pairing (unclaimed) or idle (no game): the connection code large enough
    // to read across the hall, with what it is above it.
    const label = feed.mode === 'pairing' ? 'CODE' : 'SCORE67', code = feed.code || '';
    if (!code) { frame.text(label, Math.round((WIDTH - textWidth(label)) / 2), 13, COLORS.dim); return frame; }
    frame.text(label, Math.round((WIDTH - textWidth(label)) / 2), 2, COLORS.dim);
    const shown = code.length === 6 ? `${code.slice(0, 3)} ${code.slice(3)}` : code;
    frame.big(shown, Math.round((WIDTH - (shown.length * 8 - 2)) / 2), 13, COLORS.text);
    return frame;
  }
  const home = feed.home || {}, guest = feed.guest || {};
  // Top: short names, red cards (football), possession arrow (basketball).
  const homeColor = readable(home.color), guestColor = readable(guest.color);
  const hw = frame.text(home.short || '', 1, 1, homeColor);
  const guestShort = guest.short || '';
  const gx = WIDTH - 1 - textWidth(guestShort);
  frame.text(guestShort, gx, 1, guestColor);
  for (let i = 0; i < Math.min(home.red_cards || 0, 3); i++) frame.glyph([1, 1, 1], 1, 2 + hw + i * 2, 2, COLORS.red);
  for (let i = 0; i < Math.min(guest.red_cards || 0, 3); i++) frame.glyph([1, 1, 1], 1, gx - 3 - i * 2, 2, COLORS.red);
  // Shot clock (basketball): red 5×7 digits top centre; the possession arrows
  // move beside it.
  const shot = shotShown(feed, sinceMs);
  if (shot) {
    const left = drawClock(frame, shot.text, 0, COLORS.red, shot.on);
    if (feed.possession === 'home') frame.text('<', left - 5, 1, COLORS.text);
    if (feed.possession === 'away') frame.text('>', left + shot.width + 2, 1, COLORS.text);
  } else {
    if (feed.possession === 'home') frame.text('<', 30, 1, COLORS.text);
    if (feed.possession === 'away') frame.text('>', 31, 1, COLORS.text);
  }
  // Middle: the score, colon at x 31–32.
  const narrow = (home.score || 0) >= 100 || (guest.score || 0) >= 100;
  drawScore(frame, home.score || 0, narrow ? 29 : 28, null, narrow);
  drawScore(frame, guest.score || 0, null, narrow ? 34 : 35, narrow);
  for (const y of [11, 12, 17, 18]) { frame.set(31, y, COLORS.score); frame.set(32, y, COLORS.score); }
  // Bottom: clock, period, team fouls.
  const clock = feed.clock || {};
  if (clock.visible) {
    let ms = clock.ms;
    if (clock.running) ms = clock.direction === 'down' ? Math.max(0, ms - sinceMs) : ms + sinceMs;
    drawClock(frame, clockText(ms, clock.direction === 'down'), 24, clock.running ? COLORS.running : COLORS.stopped);
  } else if (feed.phase === 'finished') {
    const word = lang === 'de' ? 'ENDE' : 'FINAL';
    frame.text(word, Math.round((WIDTH - textWidth(word)) / 2), 25, COLORS.stopped);
  }
  if (feed.period && feed.phase !== 'finished') frame.text(feed.period, 1, 26, COLORS.dim);
  if (home.fouls != null && guest.fouls != null) {
    const fouls = `${home.fouls}-${guest.fouls}`;
    frame.text(fouls, WIDTH - 1 - textWidth(fouls), 26, COLORS.dim);
  }
  if (feed.identify && Math.floor(sinceMs / 400) % 2 === 0) {
    for (let x = 0; x < WIDTH; x++) { frame.set(x, 0, COLORS.text); frame.set(x, HEIGHT - 1, COLORS.text); }
    for (let y = 0; y < HEIGHT; y++) { frame.set(0, y, COLORS.text); frame.set(WIDTH - 1, y, COLORS.text); }
  }
  return frame;
}

const SCROLL_PX_PER_S = 24, BIG_CHARS = Math.floor((WIDTH + 2) / 8);   // 8 on 64 px

/** Words into lines of at most `max` characters; null when a word is longer. */
export function wrap(text, max = BIG_CHARS) {
  const lines = [];
  for (const word of String(text).split(' ').filter(Boolean)) {
    if (word.length > max) return null;
    const last = lines.length ? lines[lines.length - 1] : null;
    if (last !== null && last.length + 1 + word.length <= max) lines[lines.length - 1] = `${last} ${word}`;
    else lines.push(word);
  }
  return lines;
}

const hue = h => {
  const f = n => { const k = (n + h / 60) % 6; return Math.round(255 * (1 - Math.max(0, Math.min(k, 4 - k, 1)))); };
  return `#${[f(5), f(3), f(1)].map(v => v.toString(16).padStart(2, '0')).join('')}`;
};

/** A message (feed.msg) instead of the score: text with icon, or a small chart. */
function renderMessage(frame, msg, sinceMs) {
  if (msg.kind === 'polonia' || msg.kind === 'bram') {
    (msg.kind === 'polonia' ? POLONIA : BRAMFELDER).forEach((v, i) => {
      if (!v) return;
      const r = Math.floor((v >> 11) * 255 / 31), g = Math.floor(((v >> 5) & 63) * 255 / 63), b = Math.floor((v & 31) * 255 / 31);
      frame.set(17 + i % 30, 1 + Math.floor(i / 30), `#${[r,g,b].map(n => n.toString(16).padStart(2, '0')).join('')}`);
    });
    return;
  }
  if (msg.kind === 'periods') return drawPeriods(frame, msg);
  if (msg.kind === 'lead') return drawLead(frame, msg);
  if (msg.effect === 'blink' && Math.floor(sinceMs / 500) % 2 === 1) return;
  const color = msg.effect === 'rainbow' ? i => hue((sinceMs / 8 + i * 45) % 360) : (msg.color || COLORS.score);
  const text = msg.text || '';
  if (!text) { frame.icon(msg.icon, 20, 4, 2); return; }
  const lines = wrap(text);
  const scroll = (y) => {
    const width = text.length * 8 - 2, period = width + WIDTH;
    frame.big(text, WIDTH - Math.floor(sinceMs * SCROLL_PX_PER_S / 1000) % period, y, color);
  };
  if (msg.icon) {
    frame.icon(msg.icon, 26, 1);
    if (lines && lines.length === 1) frame.big(lines[0], Math.round((WIDTH - (lines[0].length * 8 - 2)) / 2), 19, color);
    else scroll(19);
    return;
  }
  if (lines && lines.length <= 2) {
    const top = lines.length === 1 ? 11 : 4;
    lines.forEach((line, i) => frame.big(line, Math.round((WIDTH - (line.length * 8 - 2)) / 2), top + i * 14, color));
  } else scroll(11);
}

function chartHeader(frame, msg) {
  const home = msg.home || {}, guest = msg.guest || {};
  frame.text(home.short || '', 1, 1, readable(home.color));
  frame.text(guest.short || '', WIDTH - 1 - textWidth(guest.short || ''), 1, readable(guest.color));
}

/** Points per period: a pair of bars per period (home left, guest right), number below. */
function drawPeriods(frame, msg) {
  chartHeader(frame, msg);
  const periods = (msg.periods || []).slice(-8);
  if (!periods.length) return;
  const top = 8, bottom = 24, slot = Math.floor(WIDTH / periods.length);
  const max = Math.max(1, ...periods.flat());
  const home = readable(msg.home?.color), guest = readable(msg.guest?.color);
  const width = Math.max(1, Math.min(3, Math.floor((slot - 2) / 2)));
  periods.forEach(([h, g], i) => {
    const x = i * slot + Math.floor((slot - 2 * width - 1) / 2);
    for (const [value, bx, color] of [[h, x, home], [g, x + width + 1, guest]]) {
      const height = value ? Math.max(1, Math.round((bottom - top) * value / max)) : 0;
      for (let y = bottom - height; y < bottom; y++) for (let dx = 0; dx < width; dx++) frame.set(bx + dx, y, color);
    }
    const label = String(i + 1);
    frame.text(label, i * slot + Math.floor((slot - textWidth(label)) / 2), 26, COLORS.dim);
  });
}

/** The lead over the game: columns up (home ahead) or down (guest ahead) from a middle line. */
function drawLead(frame, msg) {
  chartHeader(frame, msg);
  const lead = msg.lead || [];
  const axis = 19, reach = 11;
  const max = Math.max(1, ...lead.map(Math.abs));
  const home = readable(msg.home?.color), guest = readable(msg.guest?.color);
  for (let x = 0; x < WIDTH; x++) frame.set(x, axis, COLORS.dim);
  lead.forEach((value, i) => {
    const x = 1 + i, height = Math.round(reach * Math.abs(value) / max);
    for (let d = 1; d <= height; d++) frame.set(x, value > 0 ? axis - d : axis + d, value > 0 ? home : guest);
  });
}

const TABLE_ROW = 6;   // 3×5 font and one free line

/** Which columns fit, and where: [{index, x}] in table order. The columns with
 * the lowest priority number come first; a gap of at least 3 px between them,
 * the space left over is shared out between the gaps. */
export function tableColumns(cols, width) {
  const order = cols.map((_, i) => i).sort((a, b) => (cols[a].prio - cols[b].prio) || (a - b));
  const chosen = [];
  let used = -3;
  for (const i of order) {
    const w = cols[i].w * 4 - 1;
    if (used + 3 + w <= width - 2) { chosen.push(i); used += 3 + w; }
  }
  chosen.sort((a, b) => a - b);
  const n = chosen.length, free = width - 2 - used;
  const extra = n > 1 ? Math.floor(free / (n - 1)) : 0, rest = n > 1 ? free % (n - 1) : 0;
  let x = 1;
  return chosen.map((index, k) => {
    const at = x;
    x += cols[index].w * 4 - 1 + 3 + extra + (k < rest ? 1 : 0);
    return {index, x: at};
  });
}

/** The pages of a table on a panel: [section, first row], the rows per page and the page to begin with. */
export function tablePages(msg, height) {
  const top = height >= 64 ? 14 : 8, perPage = Math.max(1, Math.floor((height - top + 1) / TABLE_ROW));
  const pages = [];
  let first = -1;
  (msg.sections || []).forEach((section, si) => {
    const count = Math.max(1, Math.ceil((section.rows || []).length / perPage));
    if (first < 0 && section.start) first = pages.length + Math.floor(section.start / perPage);
    for (let p = 0; p < count; p++) pages.push([si, p * perPage]);
  });
  return {pages, perPage, top, first: Math.max(0, first)};
}

const clip = (value, n) => String(value ?? '').slice(0, n);

/** Standings or schedule: a title line (with "page/pages"), on 64 px high panels
 * the column labels, then as many rows as fit; the pages change without scrolling. */
function renderTable(frame, msg, sinceMs) {
  const W = frame.width, cols = msg.cols || [];
  const {pages, perPage, top, first} = tablePages(msg, frame.height);
  if (!pages.length || !cols.length) return;
  const page = (first + Math.floor(sinceMs / (msg.page_ms || 5000))) % pages.length;
  const [si, firstRow] = pages[page];
  const section = msg.sections[si];
  let room = W - 2;
  if (pages.length > 1) {
    const indicator = `${page + 1}/${pages.length}`;
    frame.text(indicator, W - 1 - textWidth(indicator), 1, COLORS.dim);
    room -= textWidth(indicator) + 3;
  }
  frame.text(clip(section.title, Math.floor((room + 1) / 4)), 1, 1, COLORS.score);
  const placed = tableColumns(cols, W);
  const cell = (value, col, x, y, color) => {
    const shown = clip(value, col.w);
    frame.text(shown, col.align === 'r' ? x + col.w * 4 - 1 - textWidth(shown) : x, y, color);
  };
  if (top > 8) for (const {index, x} of placed) cell(cols[index].label, cols[index], x, 8, COLORS.dim);
  for (let r = 0; r < perPage; r++) {
    const row = (section.rows || [])[firstRow + r];
    if (!row) break;
    for (const {index, x} of placed) {
      const value = row[index], col = cols[index];
      const [shown, color] = Array.isArray(value) ? value : [value, col.color];
      cell(shown, col, x, top + r * TABLE_ROW, COLORS[color] || COLORS.text);
    }
  }
}

/** Draws a frame as round LEDs (unlit ones dark grey) onto a canvas. */
export function paint(canvas, frame, {brightness = 100, offline = false} = {}) {
  const ratio = window.devicePixelRatio || 1;
  const cssWidth = canvas.clientWidth || 640;
  const pitch = cssWidth / WIDTH;
  canvas.width = Math.round(cssWidth * ratio);
  canvas.height = Math.round(pitch * HEIGHT * ratio);
  const ctx = canvas.getContext('2d');
  ctx.setTransform(ratio, 0, 0, ratio, 0, 0);
  ctx.fillStyle = '#07090c';
  ctx.fillRect(0, 0, cssWidth, pitch * HEIGHT);
  const radius = pitch * 0.38, level = Math.max(0.25, brightness / 100);
  for (let y = 0; y < HEIGHT; y++) {
    for (let x = 0; x < WIDTH; x++) {
      const color = frame.pixels[y * WIDTH + x];
      ctx.beginPath();
      ctx.arc((x + 0.5) * pitch, (y + 0.5) * pitch, radius, 0, Math.PI * 2);
      if (color) {
        const [r, g, b] = rgb(color);
        ctx.fillStyle = `rgb(${Math.round(r * level)},${Math.round(g * level)},${Math.round(b * level)})`;
        ctx.shadowColor = color; ctx.shadowBlur = pitch * 0.6 * level;
      } else {
        ctx.fillStyle = '#1b1f26'; ctx.shadowBlur = 0;
      }
      ctx.fill();
    }
  }
  ctx.shadowBlur = 0;
  if (offline) { ctx.fillStyle = COLORS.red; ctx.beginPath(); ctx.arc((WIDTH - 1.5) * pitch, 1.5 * pitch, radius, 0, Math.PI * 2); ctx.fill(); }
}

/** A demo game for pages without a live game (build guide). */
export function demoFeed(startedAt) {
  const t = (performance.now() - startedAt) / 1000;
  const step = Math.floor(t / 4);
  const home = 34 + [0, 2, 2, 3, 5, 5, 7, 8][step % 8] + 8 * Math.floor(step / 8);
  const guest = 32 + [0, 0, 3, 3, 3, 5, 5, 7][step % 8] + 7 * Math.floor(step / 8);
  return {
    v: 1, mode: 'game', sport: 'basketball', phase: 'period_running', period: 'Q3', brightness: 100,
    home: {short: 'HOM', score: home, color: '#ffffff', fouls: 2 + (step % 3)},
    guest: {short: 'GUE', score: guest, color: '#ffffff', fouls: 1 + (step % 4)},
    possession: step % 2 ? 'home' : 'away',
    clock: {visible: true, running: true, direction: 'down', ms: Math.max(0, 600000 - Math.round(t * 1000) % 600000)},
  };
}

// Pages: <canvas data-led-demo> animates the demo game; <canvas data-led-slug="…"> follows a live game.
async function start() {
  const lang = document.documentElement.lang === 'en' ? 'en' : 'de';
  for (const canvas of document.querySelectorAll('canvas[data-led-demo]')) {
    const started = performance.now();
    const frameLoop = () => { paint(canvas, render(demoFeed(started), 0, {lang})); setTimeout(frameLoop, 100); };
    frameLoop();
  }
  for (const canvas of document.querySelectorAll('canvas[data-led-slug]')) {
    const slug = canvas.dataset.ledSlug, key = new URLSearchParams(location.search).get('k');
    let feed = null, received = 0, offline = false, lastSeq = 0;
    const poll = async () => {
      try {
        const response = await fetch(`/api/s/${encodeURIComponent(slug)}/led${key ? `?k=${encodeURIComponent(key)}` : ''}`, {cache: 'no-store'});
        if (!response.ok) throw new Error(String(response.status));
        const data = await response.json();
        if (data.seq >= lastSeq) { feed = data; received = performance.now(); lastSeq = data.seq; }
        offline = false;
      } catch { offline = true; }
    };
    await poll();
    setInterval(poll, 2000);
    const frameLoop = () => {
      paint(canvas, render(feed, performance.now() - received, {lang}), {offline});
      setTimeout(frameLoop, 100);
    };
    frameLoop();
  }
}
if (typeof document !== 'undefined') start();
