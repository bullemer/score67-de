// Public tournament page (/t/<slug>): live game, standings and schedule, refreshed every 5 s.
import {preferredLanguage, saveLanguage, translations, europeanDate, europeanTime, localizeVersionFooter} from './common.mjs';
const el = id => document.getElementById(id);
const slug = document.body.dataset.slug;
let lang = preferredLanguage(), words = {}, data = null, online = true;
const RUNNING = ['period_running', 'break', 'shootout'];
function node(tag, text, className) {
  const n = document.createElement(tag);
  if (text !== undefined && text !== null) n.textContent = text;
  if (className) n.className = className;
  return n;
}
function teamOf(id) { return data.teams.find(t => t.id === id) || {name: '?', color: '#888'}; }
// A side of a game: the team, or where it comes from while open ("1. Gruppe A").
function sideOf(g, i) {
  const id = i ? g.away : g.home;
  return id ? teamOf(id) : {name: (g.slots || [])[i] || '?', color: '#64748b'};
}
// "Gruppe A", "Halbfinale 1", "Finale"; nothing with only one group.
function stageOf(g) {
  if (g.stage === 'group' || !g.stage) return g.group ? `${words['tournament.group'] || 'Gruppe'} ${g.group}` : '';
  const several = data.games.filter(x => x.stage === g.stage).length > 1;
  return `${words[`tournament.stage.${g.stage}`] || g.stage}${several ? ` ${g.number}` : ''}`;
}
function standings(rows) {
  const table = node('table', null, 't-table');
  const head = node('tr');
  for (const key of ['#', 'team', 'played', 'won', 'drawn', 'lost', 'goals', 'diff', 'points']) {
    head.append(node('th', key === '#' ? '#' : words[`tournament.col.${key}`] || key, key === 'team' ? 't-team' : ''));
  }
  table.append(head, ...rows.map(r => {
    const tr = node('tr');
    const name = node('td', null, 't-team');
    const dot = node('span', null, 't-dot'); dot.style.background = r.color;
    name.append(dot, document.createTextNode(r.name));
    tr.append(node('td', r.rank), name, node('td', r.played), node('td', r.won), node('td', r.drawn), node('td', r.lost),
      node('td', `${r.for}:${r.against}`), node('td', r.diff > 0 ? `+${r.diff}` : r.diff), node('td', r.points, 't-pts'));
    return tr;
  }));
  const wrap = node('div', null, 't-scroll'); wrap.append(table);
  return wrap;
}
function render() {
  if (!data) { el('status').textContent = online ? '' : words['error.network'] || 'Offline'; return; }
  el('status').textContent = online ? '' : words['error.network'] || 'Offline';
  el('name').textContent = data.name;
  document.title = `${data.name} · Score67`;
  const start = new Date(data.starts_at);
  el('when').textContent = `${europeanDate(start, lang, {weekday: true})} · ${europeanTime(start)} · ${data.teams.length} ${words['tournament.teams']} · ${data.games.length} ${words['tournament.games']}`;
  // Now: the game being played.
  const live = data.games.filter(g => RUNNING.includes(g.phase));
  el('live-section').hidden = !live.length;
  el('live').replaceChildren(...live.map(g => {
    const card = node('a', null, 'live-game');
    card.href = `/s/${slug}?${g.active ? '' : `match=${g.match_id}&`}lang=${lang}`;
    for (const [i, score] of [[0, g.score[0]], [1, g.score[1]]]) {
      const team = sideOf(g, i);
      const row = node('div', null, 'live-team'); row.style.borderColor = team.color;
      row.append(node('span', team.name, 'live-name'), node('span', String(score), 'live-score'));
      card.append(row);
    }
    card.append(node('span', `${words['live.open']} →`, 'live-open'));
    return card;
  }));
  // Winners once the final is decided, then the standings of every group.
  const podium = data.podium || [];
  el('podium-section').hidden = !podium.length;
  el('podium').replaceChildren(...podium.map((id, i) => {
    const team = teamOf(id), li = node('li', null, 't-place');
    li.append(node('span', ['🥇', '🥈', '🥉'][i], 't-medal'), node('span', team.name));
    return li;
  }));
  const groups = data.groups || [{name: '', table: data.table}];
  el('tables').replaceChildren(...groups.flatMap(group => [
    ...(group.name ? [node('h3', `${words['tournament.group'] || 'Gruppe'} ${group.name}`)] : []),
    standings(group.table),
  ]));
  // Schedule.
  el('games').replaceChildren(...data.games.map(g => {
    const li = node('li', null, RUNNING.includes(g.phase) ? 't-live' : g.result ? 't-done' : '');
    const home = sideOf(g, 0), away = sideOf(g, 1);
    const pens = g.shootout ? ` (${(words['shootout.result'] || '{h}:{a} i. E.').replace('{h}', g.shootout[0]).replace('{a}', g.shootout[1])})` : '';
    const score = g.result ? `${g.result[0]}:${g.result[1]}${pens}` : RUNNING.includes(g.phase) ? `${g.score[0]}:${g.score[1]}` : '';
    const match = node('span', null, 't-match');
    const stage = stageOf(g);
    if (stage) match.append(node('small', stage, g.stage === 'group' ? 't-stage' : 't-stage t-ko'));
    match.append(document.createTextNode(`${home.name} – ${away.name}`));
    li.append(node('span', europeanTime(new Date(g.scheduled_at)), 't-time'), match, node('span', score, 't-result'));
    return li;
  }));
  const text = `${data.name}\n${data.link}`;
  // Organisers on another phone: the app's tournament page asks for the PIN.
  el('take-over').href = `/s/${encodeURIComponent(slug)}/tournament`;
  el('whatsapp').href = `https://wa.me/?text=${encodeURIComponent(text)}`;
}
async function setLanguage(next) {
  try {
    words = await translations(next); lang = next;
    document.documentElement.lang = lang;
    document.querySelectorAll('[data-i18n]').forEach(n => { if (words[n.dataset.i18n]) n.textContent = words[n.dataset.i18n]; });
    el('language').textContent = lang === 'de' ? 'EN' : 'DE';
    render();
  } catch { el('status').textContent = 'Verbindung fehlgeschlagen / Connection failed'; }
}
async function poll() {
  try {
    const response = await fetch(`/api/s/${encodeURIComponent(slug)}/tournament${location.search}`, {cache: 'no-store', signal: AbortSignal.timeout(5000)});
    if (!response.ok) throw new Error('tournament');
    data = await response.json(); online = true;
  } catch { online = false; }
  render();
}
el('language').onclick = () => { const next = lang === 'de' ? 'en' : 'de'; saveLanguage(next); setLanguage(next); };
localizeVersionFooter?.();
await setLanguage(lang);
await poll();
setInterval(poll, 5000);
