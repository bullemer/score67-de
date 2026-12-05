import test from 'node:test';
import assert from 'node:assert/strict';
import {render, wrap, WIDTH, tableColumns, tablePages, shotText, COLORS} from '../backend/score67/static/led.mjs';

const game = msg => ({v: 1, mode: 'game', home: {short: 'BRA', score: 41, color: '#1d4ed8'},
  guest: {short: 'TSV', score: 38, color: '#c8102e'}, clock: {visible: false}, msg});
const lit = frame => frame.pixels.filter(Boolean).length;

test('message text wraps into two big lines of eight, longer words scroll', () => {
  assert.deepEqual(wrap('LETS GO BRA!'), ['LETS GO', 'BRA!']);
  assert.deepEqual(wrap('DEFENSE'), ['DEFENSE']);
  assert.equal(wrap('WILLKOMMENSGRUSS'), null);
  assert.equal(wrap('HALLO AN ALLE FANS HIER').length, 4);
});

test('a message replaces the score while it lasts, then the score returns', () => {
  const feed = game({kind: 'text', text: 'DANKE!', icon: 'heart', ms: 5000, color: '#ffa31a'});
  const during = render(feed, 1000), after = render(feed, 5001), score = render(game(null), 1000);
  assert.notDeepEqual(during.pixels, score.pixels);
  assert.deepEqual(after.pixels, score.pixels);
  assert.equal(during.pixels[2 * WIDTH + 28], '#ef4444');   // the heart, top middle
});

test('blink hides every other half second; scrolling text moves', () => {
  const blink = game({kind: 'text', text: 'GO', effect: 'blink', ms: 9000});
  assert.ok(lit(render(blink, 100)) > 0);
  assert.equal(lit(render(blink, 600)), 0);
  const scroll = game({kind: 'text', text: 'WILLKOMMEN IN DER HALLE', ms: 9000});
  assert.notDeepEqual(render(scroll, 500).pixels, render(scroll, 1500).pixels);
});

test('charts: period bars and the lead curve in team colours', () => {
  const periods = render(game({kind: 'periods', periods: [[18, 12], [0, 0]], ms: 9000,
    home: {short: 'BRA', color: '#1d4ed8'}, guest: {short: 'TSV', color: '#c8102e'}}), 0);
  assert.ok(periods.pixels.includes('#1d4ed8') && periods.pixels.includes('#c8102e'));
  const lead = render(game({kind: 'lead', lead: [0, 3, -2], ms: 9000,
    home: {short: 'BRA', color: '#1d4ed8'}, guest: {short: 'TSV', color: '#c8102e'}}), 0);
  assert.equal(lead.pixels[18 * WIDTH + 2], '#1d4ed8');    // home ahead: above the line
  assert.equal(lead.pixels[20 * WIDTH + 3], '#c8102e');    // guest ahead: below
});

test('Polonia logo replaces the game briefly', () => {
  const feed = game({kind: 'polonia', ms: 5000});
  assert.ok(lit(render(feed, 1000)) > 100);
  assert.deepEqual(render(feed, 5001).pixels, render(game(null), 5001).pixels);
});

test('Bramfelder logo replaces the game briefly', () => {
  const feed = game({kind: 'bram', ms: 5000});
  assert.ok(lit(render(feed, 1000)) > 100);
  assert.deepEqual(render(feed, 5001).pixels, render(game(null), 5001).pixels);
});

const col = (label, w, align, prio, color = 'text') => ({label, w, align, prio, color});
const standingsCols = [col('#', 2, 'r', 0, 'dim'), col('TEAM', 3, 'l', 0), col('SP', 2, 'r', 2, 'dim'), col('S', 2, 'r', 4),
  col('N', 2, 'r', 4), col('+/-', 4, 'r', 3), col('PKT', 3, 'r', 1, 'score')];

test('table columns: the important ones on 64 px, all on 128 px, gaps shared out', () => {
  const narrow = tableColumns(standingsCols, 64), wide = tableColumns(standingsCols, 128);
  assert.deepEqual(narrow.map(c => standingsCols[c.index].label), ['#', 'TEAM', 'SP', 'S', 'PKT']);   // +/- (4 wide) no longer fits
  assert.deepEqual(wide.map(c => standingsCols[c.index].label), ['#', 'TEAM', 'SP', 'S', 'N', '+/-', 'PKT']);
  assert.equal(narrow[0].x, 1);
  const last = narrow[narrow.length - 1];
  assert.equal(last.x + 3 * 4 - 1, 63);   // the last column ends at the right edge (1 px margin)
});

test('table pages: four rows on 64 × 32, eight on 64 px high; groups never share a page; start page', () => {
  const rows = n => Array.from({length: n}, (_, i) => [String(i + 1), 'T' + i]);
  const msg = {sections: [{title: 'A', rows: rows(5)}, {title: 'B', rows: rows(3)}]};
  assert.deepEqual(tablePages(msg, 32).pages, [[0, 0], [0, 4], [1, 0]]);
  assert.deepEqual(tablePages(msg, 64).pages, [[0, 0], [1, 0]]);
  const schedule = {sections: [{title: 'S', start: 9, rows: rows(12)}]};
  assert.equal(tablePages(schedule, 32).first, 2);
  assert.equal(tablePages(schedule, 64).first, 1);
});

test('a table replaces the score, pages change without scrolling, larger panels get their own size', () => {
  const msg = {kind: 'table', page_ms: 5000, ms: 30000, cols: standingsCols,
    sections: [{title: 'TABELLE', rows: Array.from({length: 6}, (_, i) => [String(i + 1), 'T' + i, '3', '2', '1', '+4', '6'])}]};
  const first = render(game(msg), 100), same = render(game(msg), 4900), second = render(game(msg), 5100);
  assert.deepEqual(first.pixels, same.pixels);
  assert.notDeepEqual(first.pixels, second.pixels);
  assert.ok(lit(first) > 150);
  const big = render(game(msg), 100, {width: 128, height: 64});
  assert.equal(big.pixels.length, 128 * 64);
  assert.ok(lit(big) > lit(first));
  assert.deepEqual(render(game(msg), 30001).pixels, render(game(null), 30001).pixels);
});

test('shot clock: whole seconds, tenths below 5 s, 0 at the end', () => {
  assert.equal(shotText(24000), '24');
  assert.equal(shotText(14999), '14');
  assert.equal(shotText(4999), '4.9');
  assert.equal(shotText(4999, false), '4');
  assert.equal(shotText(0), '0');
  assert.equal(shotText(-50), '0');
});

test('shot clock is drawn in red for basketball only, blinks at 0, hidden when not visible', () => {
  const base = {v: 1, mode: 'game', sport: 'basketball', phase: 'period_running', period: 'Q1',
    home: {short: 'BRA', score: 2, color: '#1d4ed8'}, guest: {short: 'TSV', score: 0, color: '#c8102e'},
    clock: {visible: true, running: true, direction: 'down', ms: 300000}};
  const red = (feed, t, size = {}) => render(feed, t, size).pixels.filter(p => p === COLORS.red).length;
  const running = {...base, shot: {visible: true, running: true, ms: 2000}};
  assert.ok(red(running, 0) > 0);
  assert.ok(red(running, 2100) > 0);      // at 0, blink on
  assert.equal(red(running, 2300), 0);    // blink off
  assert.ok(red(running, 6000) > 0);      // after 3 s it stays lit
  assert.equal(red({...base, shot: {visible: false, running: true, ms: 2000}}, 0), 0);
  assert.equal(red({...running, sport: 'football'}, 0), 0);
  assert.ok(red(running, 0, {width: 64, height: 64}) > 0);
  assert.equal(render(running, 0, {width: 128, height: 64}).pixels.length, 128 * 64);
});
