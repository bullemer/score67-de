import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {runInNewContext} from 'node:vm';

const code = readFileSync(new URL('../backend/score67/static/analytics.js', import.meta.url), 'utf8');

function visit(tag, storage, hostname = 'score67.de', search = '?lang=en', referrer = 'https://google.com/') {
  const panel = {hidden: true, querySelectorAll: () => [accept, decline], querySelector: () => decline};
  const settings = {hidden: true}, accept = {value: 'yes'}, decline = {value: 'no', focus() {}};
  const tags = [], deleted = [];
  const document = {
    currentScript: {dataset: {tag, path: '/features'}},
    referrer,
    getElementById: name => name === 'analytics-settings' ? settings : panel,
    createElement: () => ({}), head: {append: script => tags.push(script.src)},
    get cookie() { return '_ga=abc; _ga_TEST=abc; score67_device=xyz'; },
    set cookie(value) { deleted.push(value.split('=')[0]); },
  };
  const window = {addEventListener() {}};
  const location = {hostname, origin: 'https://' + hostname, pathname: '/features', search, reload() { this.reloaded = true; }};
  const localStorage = {getItem: key => storage.get(key), setItem: (key, v) => storage.set(key, v)};
  runInNewContext(code, {window, location, document, localStorage, URL});
  return {panel, accept, decline, settings, tags, window, location, deleted};
}

for (const tag of ['G-TEST123456', 'GTM-TEST123']) {
  test(tag + ' loads once after opt-in and stops on withdrawal', () => {
    const storage = new Map();
    const first = visit(tag, storage);
    assert.equal(first.panel.hidden, false);
    assert.deepEqual(first.tags, []);
    first.decline.onclick();
    const second = visit(tag, storage);
    assert.deepEqual(second.tags, []);
    assert.equal(second.panel.hidden, true);
    second.settings.onclick();
    second.accept.onclick();
    second.settings.onclick();
    second.accept.onclick();
    assert.deepEqual(second.tags, ['https://www.googletagmanager.com/' +
      (tag.startsWith('GTM-') ? 'gtm.js' : 'gtag/js') + '?id=' + tag]);
    // The automatic page view may run before config. Set privacy options first.
    const [consent, defaults] = second.window.dataLayer;
    assert.equal(consent[0], 'consent');
    assert.equal(defaults[0], 'set');
    assert.equal(defaults[1].cookie_expires, 180 * 86400);
    assert.equal(defaults[1].page_location, 'https://score67.de/features');
    const queue = JSON.stringify(second.window.dataLayer);
    assert.doesNotMatch(queue, /secret|private-code/);
    assert.match(queue, /ad_storage":"denied/);
    assert.equal(visit(tag, storage, 'score67.de', '?pin=secret').tags.length, 0);
    assert.equal(visit(tag, storage, 'score67.de', '', 'https://score67.de/s/private-code').tags.length, 0);
    assert.equal(visit(tag, storage, 'localhost').tags.length, 0);
    const third = visit(tag, storage);
    assert.equal(third.tags.length, 1);
    third.settings.onclick();
    third.decline.onclick();
    assert.equal(third.location.reloaded, true);
    assert.deepEqual(new Set(third.deleted), new Set(['_ga', '_ga_TEST']));
    assert.deepEqual(visit(tag, storage).tags, []);
  });
}
