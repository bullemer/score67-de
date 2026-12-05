import {translations, preferredLanguage, saveLanguage, clockText, periodLabel, eventTime, DelayedStates, shotMs, shotText, gameLeftMs} from './common.mjs';
import {unlock, buzz} from './buzzer.mjs';
const overlay = document.body.classList.contains('overlay');
const params = new URLSearchParams(location.search);
const slug = document.body.dataset.slug;
const historyMatch = !overlay && params.get('match');
// The overlay key lets OBS keep showing a private board.
const key = params.get('k');
const keyQuery = key ? `?k=${encodeURIComponent(key)}` : '';
const endpoint = (historyMatch ? `/api/s/${slug}/matches/${encodeURIComponent(historyMatch)}/state` : `/api/s/${slug}/state`) + keyQuery;
const el = id => document.getElementById(id);
const queue = new DelayedStates();
let state, lang = preferredLanguage(), words = {}, socket, reconnect = 500;
let serverAt = Date.now(), receivedAt = performance.now(), online = false, pollBusy = false, lastReceived = -1;
let languageVersion = 0, logSignature = '', audienceCount = null;
function renderAudience() {
  if (!overlay && el('watching-now')) el('watching-now').textContent =
    (words['watching.now'] || 'Watching now: {n}').replace('{n}', audienceCount ?? '–');
}
// Spectator page: simple (score only) or extended (scorers / player points).
let tickerView = 'simple';
try { tickerView = localStorage.getItem('score67-ticker-view') || 'simple'; } catch { /* optional */ }
function applyView() {
  if (overlay) return;
  const extended = tickerView === 'extended';
  document.body.classList.toggle('extended', extended);
  el('details').hidden = !extended;
  el('view-simple').setAttribute('aria-selected', String(!extended));
  el('view-extended').setAttribute('aria-selected', String(extended));
}
if (!overlay) {
  for (const mode of ['simple', 'extended']) {
    el(`view-${mode}`).onclick = () => {
      tickerView = mode;
      try { localStorage.setItem('score67-ticker-view', mode); } catch { /* optional */ }
      logSignature = '';
      applyView();
    };
  }
  applyView();
}
function node(tag, text, className) {
  const n = document.createElement(tag);
  if (text != null) n.textContent = text;
  if (className) n.className = className;
  return n;
}
// An entry keeps the player as booked; a name typed in later comes from the squad as it is now.
function playerLabel(player) {
  if (!player) return '';
  const name = player.name || ['home', 'away'].flatMap(team => state[team]?.squad || []).find(p => p.id === player.id)?.name;
  return [player.number ? `#${player.number}` : '', name].filter(Boolean).join(' ');
}
function renderDetails() {
  const active = (state.events || []).filter(e => !e.cancelled && !e.corrected);
  const basketball = state.sport === 'basketball';
  if (state.sport === 'tennis') { el('scorers').hidden = true; el('stats').hidden = true; return; }
  el('scorers').hidden = basketball;
  el('stats').hidden = !basketball;
  if (!basketball) {
    // Football: goals in chronological order with the running score.
    const goals = active.filter(e => e.type === 'score' || e.type === 'score_adjust');
    const running = {home: 0, away: 0};
    el('scorers-empty').hidden = goals.length > 0;
    el('scorer-list').replaceChildren(...goals.map(e => {
      running[e.team] += e.points;
      const row = node('li');
      row.style.borderColor = state[e.team].color;
      const who = e.type === 'score_adjust'
        ? `${words.score_adjust} ${e.points > 0 ? '+' : ''}${e.points}`
        : playerLabel(e.player) || words['ticker.team_goal'];
      row.append(node('span', eventTime(e, state, words), 'scorer-minute'),
        node('span', `${who}${e.detail === 'penalty' ? ` (${words['console.penalty_short']})` : e.detail === 'own_goal' ? ` (${words['console.own_goal_short']})` : ''}`, 'scorer-name'),
        node('span', state[e.team].short, 'scorer-team'),
        node('strong', `${running.home}:${running.away}`, 'scorer-score'));
      return row;
    }));
    return;
  }
  // Basketball: points per player (all squad players) and team points without a player.
  const tables = ['home', 'away'].map(team => {
    const rows = new Map();
    for (const p of state[team].squad || []) rows.set(p.id, {player: p, pts: 0});
    let teamPoints = 0;
    for (const e of active) {
      if (e.team !== team || !['score', 'score_adjust'].includes(e.type)) continue;
      if (e.type === 'score' && e.player) {
        if (!rows.has(e.player.id)) rows.set(e.player.id, {player: e.player, pts: 0});
        rows.get(e.player.id).pts += e.points;
      } else teamPoints += e.points;
    }
    const sorted = [...rows.values()].sort((a, b) => b.pts - a.pts || (Number(a.player.number) || 999) - (Number(b.player.number) || 999));
    const box = node('div', null, 'team-stats');
    box.style.borderColor = state[team].color;
    box.append(node('h3', state[team].name));
    const table = node('table');
    for (const {player, pts} of sorted) {
      const tr = node('tr', null, pts ? '' : 'zero');
      tr.append(node('td', player.number ? `#${player.number}` : '', 'num'), node('td', player.name || ''), node('td', String(pts), 'pts'));
      table.append(tr);
    }
    if (teamPoints || !sorted.length) {
      const tr = node('tr', null, 'team-row');
      tr.append(node('td', '', 'num'), node('td', words['ticker.team_points']), node('td', String(teamPoints), 'pts'));
      table.append(tr);
    }
    const total = node('tr', null, 'total');
    total.append(node('td', '', 'num'), node('td', words['stats.total_short']), node('td', String(state[team].score), 'pts'));
    table.append(total);
    box.append(table);
    return box;
  });
  el('stats-body').replaceChildren(...tables);
  const periods = state.home.period_scores || [];
  const head = node('tr');
  head.append(node('th', ''));
  periods.forEach((_, i) => head.append(node('th', i >= state.period_count ? `OT${i - state.period_count + 1}` : state.period_count === 4 ? `Q${i + 1}` : `${i + 1}`)));
  const lines = ['home', 'away'].map(team => {
    const tr = node('tr');
    tr.append(node('th', state[team].short));
    (state[team].period_scores || []).forEach(v => tr.append(node('td', String(v))));
    return tr;
  });
  el('periods').replaceChildren(head, ...lines);
}
if (overlay && params.get('preview') === '1') document.body.classList.add('preview');
function delayFor(s) {
  const raw = params.has('delay') ? Number(params.get('delay')) : s.overlay.delay_ms;
  return overlay && Number.isFinite(raw) ? Math.max(0, Math.min(raw, 30000)) : 0;
}
async function setLanguage(next) {
  const version = ++languageVersion;
  const translated = await translations(next);
  if (version !== languageVersion) return;
  lang = next; words = translated;
  renderAudience();
  document.documentElement.lang = lang;
  document.querySelectorAll('[data-i18n]').forEach(e => e.textContent = words[e.dataset.i18n]);
  if (el('language')) el('language').textContent = lang === 'de' ? 'EN' : 'DE';
}
// An OBS source loaded while the server restarts must not stay blank for the
// rest of the stream: keep trying until the texts arrive.
for (let wait = 500; ; wait = Math.min(wait * 2, 5000)) {
  try { await setLanguage(lang); break; } catch { await new Promise(done => setTimeout(done, wait)); }
}
if (el('language')) el('language').onclick = () => { const next = lang === 'de' ? 'en' : 'de'; saveLanguage(next); setLanguage(next); };
function receive(s, latency = 0) {
  if (s.server_now < lastReceived) return;
  lastReceived = s.server_now;
  serverAt = s.server_now + latency; receivedAt = performance.now(); online = true;
  queue.push(s, performance.now() + delayFor(s));
}
function render() {
  const next = queue.take(performance.now());
  if (next) {
    state = next;
    if (overlay && !params.has('lang') && state.language !== lang) setLanguage(state.language);
  }
  if (!state) return;
  if (!state.match_id) {
    el('scoreboard').hidden = true;
    if (!overlay) { el('match-events').hidden = true; el('event-list').replaceChildren(); el('details').hidden = true; logSignature = ''; }
    if (el('connection')) el('connection').textContent = words.no_match;
    return;
  }
  const venue = state.location;
  el('venue').hidden = !venue;
  el('venue-link').textContent = venue ? `${overlay ? '' : '📍 '}${venue.label || `${venue.lat.toFixed(5)}, ${venue.lng.toFixed(5)}`}` : '';
  if (venue) {
    el('venue-link').href = `https://www.google.com/maps/search/?api=1&query=${encodeURIComponent(`${venue.lat},${venue.lng}`)}`;
    el('venue-link').title = words['location.open'];
  } else el('venue-link').removeAttribute('href');
  const o = state.overlay;
  let view = o.view;
  if (view !== 'hidden' && o.auto_big && ['break', 'shootout', 'finished'].includes(state.phase)) view = 'score_big';
  if (params.get('view') === 'small') view = 'scoreboard';
  if (params.get('view') === 'big') view = 'score_big';
  if (!overlay) view = 'score_big';
  const small = view === 'scoreboard';
  const right = params.has('pos') ? params.get('pos') === 'tr' : o.position === 'top_right';
  el('scoreboard').hidden = view === 'hidden';
  el('scoreboard').className = `scoreboard ${small ? 'small' : 'big'} ${right ? 'right' : ''} ${state.sport === 'tennis' ? 'tennis' : ''}`;
  for (const team of ['home', 'away']) {
    el(`${team}-name`).textContent = state[team][small ? 'short' : 'name'];
    el(`${team}-score`).textContent = state[team].score;
    const logo = el(`${team}-logo`);
    logo.hidden = !state[team].logo;
    if (state[team].logo && logo.getAttribute('src') !== state[team].logo) logo.src = state[team].logo;
    const fouls = el(`${team}-fouls`);
    fouls.hidden = state.sport !== 'basketball' || !state.team_fouls_enabled;
    fouls.textContent = `${words.team_fouls}: ${state[team].counters?.team_fouls || 0}`;
    for (const color of ['red', 'yellow']) {
    const count = state[team].counters?.[`${color}_cards`] || 0;
    const cards = el(`${team}-${color === 'red' ? 'cards' : 'yellow'}`);
    cards.hidden = count === 0;
    cards.setAttribute('aria-label', `${state[team].name}: ${count} ${words[`${color}_cards`]}`);
    if (cards.dataset.count !== String(count)) {
      cards.dataset.count = String(count);
      const icons = Array.from({length: Math.min(count, 5)}, () => {
        const icon = document.createElement('i');
        icon.className = `${color}-card`;
        icon.setAttribute('aria-hidden', 'true');
        return icon;
      });
      if (count > 5) {
        const extra = document.createElement('b');
        extra.textContent = `+${count - 5}`;
        icons.push(extra);
      }
      cards.replaceChildren(...icons);
    }
    }
    document.querySelector(`.team.${team}`).style.borderColor = state[team].color;
  }
  // Penalty shootout: one mark per kick (● scored, ○ missed) and its result.
  const shootout = state.shootout;
  el('shootout').hidden = !shootout;
  if (shootout) {
    for (const team of ['home', 'away']) {
      const kicks = el(`${team}-kicks`);
      kicks.replaceChildren(...shootout.kicks.filter(k => k.team === team).map(k => node('i', k.scored ? '●' : '○', k.scored ? 'scored' : 'missed')));
      kicks.setAttribute('aria-label', `${state[team].name}: ${shootout.score[team === 'home' ? 0 : 1]}`);
    }
    const [h, a] = shootout.score;
    // While it runs, the time row shows the score ("i. E. 3:3"); afterwards this line.
    el('shootout-result').textContent = state.phase === 'finished'
      ? (words['shootout.result'] || '{h}:{a}').replace('{h}', h).replace('{a}', a) : '';
  }
  const tennis = state.sport === 'tennis' ? state.tennis : null;
  el('tennis-score').hidden = !tennis;
  if (tennis) {
    const table = node('table');
    const header = node('tr');
    header.append(node('th', words['tennis.player']));
    tennis.set_scores.forEach((_, i) => header.append(node('th', `${words['tennis.set']} ${i + 1}`)));
    if (state.phase !== 'finished') {
      header.append(node('th', words['tennis.games']));
      if (tennis.mode === 'detailed' || tennis.tiebreak) header.append(node('th', tennis.tiebreak ? words['tennis.tiebreak'] : words['tennis.points']));
    }
    table.append(header);
    ['home', 'away'].forEach((side, i) => {
      const row = node('tr');
      row.style.borderLeft = `4px solid ${state[side].color}`;
      row.append(node('th', `${state.phase !== 'finished' && tennis.server === i ? '● ' : ''}${state[side][small ? 'short' : 'name']}`));
      tennis.set_scores.forEach(set => row.append(node('td', `${set.games[i]}${set.tiebreak ? ` (${set.tiebreak[i]})` : ''}`)));
      if (state.phase !== 'finished') {
        row.append(node('td', tennis.games[i]));
        if (tennis.mode === 'detailed' || tennis.tiebreak) row.append(node('td', tennis.point_labels[i]));
      }
      table.append(row);
    });
    el('tennis-score').replaceChildren(node('div', `${words['tennis.sets']}: ${tennis.sets.join(' – ')} · ${words[`tennis.best_of_${tennis.best_of}`]}`), table);
  }
  if (!overlay && logSignature !== `${state.match_id}:${state.revision}:${lang}`) {
    logSignature = `${state.match_id}:${state.revision}:${lang}`;
    const entries = (state.events || []).filter(e => ['score','score_adjust','red_card','yellow_card','score_correction','red_card_correction','yellow_card_correction','team_foul','team_foul_correction','timeout','timeout_correction','rebound','assist','free_throw_missed','one_missed','two_missed','three_missed','tennis_point','tennis_game','tennis_set','shootout_start','shootout_kick'].includes(e.type)).slice(-30).reverse();
    el('match-events').hidden = entries.length === 0;
    el('event-list').replaceChildren(...entries.map(event => {
      const row = document.createElement('li');
      const player = event.player;
      const who = playerLabel(player);
      const minute = eventTime(event, state, words);
      const signed = `${event.points > 0 ? '+' : ''}${event.points}`;
      const label = event.type === 'shootout_kick' ? words[event.scored ? 'shootout.kick_scored' : 'shootout.kick_missed']
        : event.type === 'score_adjust' ? `${words.score_adjust} ${signed}`
        : event.second_yellow ? words['console.yellow_red_short']
        : event.detail === 'own_goal' ? `${words[event.type]} (${words['console.own_goal_short']})`
        : state.sport === 'basketball' && event.type.startsWith('score') ? signed : (words[event.type] || words[`tennis.${event.type.replace('tennis_', 'add_')}`] || event.type);
      row.textContent = [minute, label, state[event.team].name, who, event.cancelled ? words.cancelled : event.corrected ? words['event.corrected'] : ''].filter(Boolean).join(' · ');
      if (event.cancelled || event.corrected) row.className = 'cancelled';
      return row;
    }));
    if (tickerView === 'extended') renderDetails();
  }
  const shown = serverAt + performance.now() - receivedAt - delayFor(state);
  el('clock').textContent = clockText(state, shown);
  const shot = shotMs(state, shown);
  el('shot').hidden = shot === null;
  if (shot !== null) {
    el('shot').textContent = shotText(shot);
    el('shot').classList.toggle('low', shot < 5000);
  }
  sounds(state, shot, gameLeftMs(state, shown));
  el('period').textContent = periodLabel(state, words);
  el('phase').textContent = words[state.phase === 'break' && state.period_count === 2 ? 'halftime' : state.sport === 'basketball' && state.phase === 'pre_game' ? 'basketball.ready' : state.phase] || '';
  if (el('connection')) el('connection').textContent = words[online ? 'connected' : 'offline'];
  if (!overlay) {
    el('menu-description').hidden = !state.description;
    el('menu-description').textContent = state.description || '';
    el('menu-creator').hidden = !state.creator;
    el('menu-creator').textContent = state.creator ? (words['creator.by'] || '{name}').replace('{name}', state.creator) : '';
    el('stream-link').hidden = !state.stream_url;
    if (state.stream_url) el('stream-link').href = state.stream_url;
    document.body.classList.toggle('offline', !online);
    // Long scores (100+) get a smaller size so both always fit.
    el('scoreboard').dataset.digits = String(Math.max(String(state.home.score).length, String(state.away.score).length));
  }
}
// Buzzer (spectator / big screen only, after a click): when the shot clock
// runs out and when a basketball period ends, once per moment.
let soundOn = false, lastShot = null, lastGame = null, lastPhase = null, lastBuzz = 0;
function setSound(on) {
  soundOn = on;
  if (on) unlock();
  const button = el('sound-toggle');
  if (!button) return;
  button.setAttribute('aria-pressed', String(on));
  button.dataset.i18n = on ? 'buzzer.sound_on' : 'buzzer.sound_off';
  button.textContent = words[on ? 'buzzer.sound_on' : 'buzzer.sound_off'] || (on ? '🔔' : '🔕');
}
if (!overlay && el('sound-toggle')) el('sound-toggle').onclick = () => setSound(!soundOn);
function sounds(s, shot, game) {
  const now = performance.now();
  const ring = seconds => { if (soundOn && now - lastBuzz > 1500 && buzz(seconds)) lastBuzz = now; };
  const same = lastPhase !== null && s.match_id === lastPhase.match;
  // The end of the period wins over a shot clock running out at the same moment.
  if (same && ((lastGame > 0 && game === 0) || (lastPhase.phase === 'period_running' && s.phase !== 'period_running' && s.sport === 'basketball'))) ring(1.6);
  if (same && lastShot > 0 && shot === 0) ring(0.8);
  lastShot = shot; lastGame = game; lastPhase = {match: s.match_id, phase: s.phase};
}
setInterval(render, 100);
async function poll() {
  if (pollBusy) return;
  pollBusy = true;
  const start = performance.now();
  try {
    const response = await fetch(endpoint, {cache:'no-store', signal:AbortSignal.timeout(5000)});
    if (response.status === 410) {
      state = null;
      queue.queue = [];
      el('scoreboard').hidden = true;
      if (!overlay) { el('match-events').hidden = true; el('event-list').replaceChildren(); el('details').hidden = true; logSignature = ''; }
      if (el('connection')) el('connection').textContent = words['error.match_deleted'];
      return;
    }
    if (response.status === 403) { location.reload(); return; }  // Made private: show the notice.
    if (!response.ok) throw new Error('state');
    receive(await response.json(), (performance.now() - start) / 2);
  } catch { online = false; } finally { pollBusy = false; }
}
function connect() {
  socket = new WebSocket(`${location.protocol === 'https:' ? 'wss:' : 'ws:'}//${location.host}/ws/s/${slug}${keyQuery}`);
  socket.onopen = () => { reconnect = 500; online = true; };
  socket.onmessage = event => { try { receive(JSON.parse(event.data)); } catch { /* Keep last valid state. */ } };
  socket.onclose = () => { online = false; setTimeout(connect, reconnect); reconnect = Math.min(5000, reconnect * 2); };
  socket.onerror = () => socket.close();
}
await poll(); if (!historyMatch) connect();
setInterval(() => { if (historyMatch || socket?.readyState !== WebSocket.OPEN) poll(); }, 2000);
setInterval(poll, 15000);

// Only visible spectator pages register presence; OBS and LED feeds never do.
let audienceBusy = false;
async function refreshAudience() {
  if (overlay || document.hidden || audienceBusy) return;
  audienceBusy = true;
  try {
    const response = await fetch(`/api/s/${encodeURIComponent(slug)}/audience`, {
      method: 'POST', headers: {'Content-Type': 'application/json'}, body: '{}',
      signal: AbortSignal.timeout(5000),
    });
    if (!response.ok) return;
    const data = await response.json();
    audienceCount = data.watching_now;
    renderAudience();
  } catch { audienceCount = null; renderAudience(); }
  finally { audienceBusy = false; }
}
if (!overlay) {
  refreshAudience();
  setInterval(refreshAudience, 20000);
  document.addEventListener('visibilitychange', refreshAudience);
  window.addEventListener('pageshow', refreshAudience);
}
