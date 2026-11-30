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
    for (const [side, score] of [['home', g.score[0]], ['away', g.score[1]]]) {
      const team = teamOf(g[side]);
      const row = node('div', null, 'live-team'); row.style.borderColor = team.color;
      row.append(node('span', team.name, 'live-name'), node('span', String(score), 'live-score'));
      card.append(row);
    }
    card.append(node('span', `${words['live.open']} →`, 'live-open'));
    return card;
  }));
  // Standings.
  const head = node('tr');
  for (const key of ['#', 'team', 'played', 'won', 'drawn', 'lost', 'goals', 'diff', 'points']) {
    head.append(node('th', key === '#' ? '#' : words[`tournament.col.${key}`] || key, key === 'team' ? 't-team' : ''));
  }
  const rows = data.table.map(r => {
    const tr = node('tr');
    const name = node('td', null, 't-team');
    const dot = node('span', null, 't-dot'); dot.style.background = r.color;
    name.append(dot, document.createTextNode(r.name));
    tr.append(node('td', r.rank), name, node('td', r.played), node('td', r.won), node('td', r.drawn), node('td', r.lost),
      node('td', `${r.for}:${r.against}`), node('td', r.diff > 0 ? `+${r.diff}` : r.diff), node('td', r.points, 't-pts'));
    return tr;
  });
  el('table').replaceChildren(head, ...rows);
  // Schedule.
  el('games').replaceChildren(...data.games.map(g => {
    const li = node('li', null, RUNNING.includes(g.phase) ? 't-live' : g.result ? 't-done' : '');
    const home = teamOf(g.home), away = teamOf(g.away);
    const score = g.result ? `${g.result[0]}:${g.result[1]}` : RUNNING.includes(g.phase) ? `${g.score[0]}:${g.score[1]}` : '';
    li.append(node('span', europeanTime(new Date(g.scheduled_at)), 't-time'), node('span', `${home.name} – ${away.name}`), node('span', score, 't-result'));
    return li;
  }));
  const text = `${data.name}\n${data.link}`;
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
