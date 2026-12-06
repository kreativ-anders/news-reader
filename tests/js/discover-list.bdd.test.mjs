// Gherkin: gherkin/executable/discover_list.feature
// Source: tools/discover-feeds.json, tools/discover-render.php (set_discover), feeds.html
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { spawnSync } from 'node:child_process';
import { join } from 'node:path';
import { runFeature, ROOT } from '../support/gherkin.mjs';

const LIST = JSON.parse(readFileSync(join(ROOT, 'tools/discover-feeds.json'), 'utf8'));
const all = () => Object.entries(LIST.feeds).flatMap(([lang, feeds]) => feeds.map((f) => ({ ...f, lang })));
// INFO: [href, feed address] of every Add link in a block of HTML
const addLinks = (html) => [...html.matchAll(/<a [^>]*href="([^"]*\?add=([^"]*))"[^>]*data-add="[^"]*"/g)].map((m) => [m[1], decodeURIComponent(m[2])]);

// INFO: renders a list through tools/discover-render.php with the German texts, as the build does
const render = (list) => {
  const php = `require 'tools/discover-render.php';
    $d = array_replace_recursive(json_decode(file_get_contents('i18n/en.json'), true), json_decode(file_get_contents('i18n/de.json'), true));
    $t = function (string $k) use ($d) { foreach (explode('.', $k) as $p) $d = $d[$p] ?? null; return $d; };
    try { echo set_discover("<!-- i18n:discover -->\n<!-- /i18n:discover -->", json_decode($argv[1], true), 'de', $t); }
    catch (RuntimeException $e) { fwrite(STDERR, $e->getMessage()); exit(1); }`;
  return spawnSync('php', ['-r', php, JSON.stringify(list)], { cwd: ROOT, encoding: 'utf8' });
};
const tech = (name, sponsored) => ({ cat: 'tech', name, site: 'example.org', url: `https://example.org/${encodeURIComponent(name)}`, ...(sponsored && { sponsored }) });

runFeature('gherkin/executable/discover_list.feature', (s) => {
  s.step('the curated feed list', (w) => { w.list = LIST; });
  s.step('every feed has a known topic, a name, a site and an https address', () => {
    for (const f of all()) {
      assert.ok(LIST.categories.includes(f.cat), `${f.name}: unknown topic ${f.cat}`);
      assert.ok(f.name?.trim() && f.site?.trim(), `${f.url}: name and site`);
      assert.equal(new URL(f.url).protocol, 'https:', f.url);
    }
  });
  s.step('no address appears twice within a language', () => {
    for (const [lang, feeds] of Object.entries(LIST.feeds)) {
      const urls = feeds.map((f) => f.url);
      assert.equal(new Set(urls).size, urls.length, `${lang} lists an address twice`);
    }
  });
  s.step('every YouTube feed is a channel video feed', () => {
    for (const f of all().filter((x) => x.cat === 'youtube')) {
      assert.match(f.url, /^https:\/\/www\.youtube\.com\/feeds\/videos\.xml\?channel_id=UC[\w-]{22}$/, f.name);
    }
  });
  s.step('its check date is a valid day up to today', () => {
    const d = new Date(LIST.checked + 'T00:00:00Z');
    assert.match(LIST.checked, /^\d{4}-\d{2}-\d{2}$/);
    assert.equal(d.toISOString().slice(0, 10), LIST.checked);
    assert.ok(d <= new Date());
  });
  s.step('{string} has {int} feeds in every topic', (w, lang, n) => {
    const feeds = LIST.feeds[lang] || [];
    for (const cat of LIST.categories) assert.equal(feeds.filter((f) => f.cat === cat).length, n, `${lang}: ${cat}`);
  });

  s.step('{string} is true or missing, and no language has two sponsored feeds in one topic', (w, key) => {
    for (const f of all()) assert.ok(f[key] === undefined || f[key] === true, `${f.name}: ${key}`);
    for (const [lang, feeds] of Object.entries(LIST.feeds)) {
      for (const cat of LIST.categories) assert.ok(feeds.filter((f) => f.cat === cat && f.sponsored).length <= 1, `${lang}/${cat}`);
    }
  });
  s.step('a German list with a paid tech feed first and two free ones', (w) => {
    w.list = { checked: '2026-12-06', categories: ['tech'], feeds: { de: [tech('Paid Tech', true), tech('Free One'), tech('Free Two')] } };
  });
  s.step('a German list with two paid tech feeds', (w) => {
    w.list = { checked: '2026-12-06', categories: ['tech'], feeds: { de: [tech('Paid A', true), tech('Paid B', true)] } };
  });
  s.step('the list is rendered', (w) => { w.out = render(w.list); });
  s.step('the paid feed is the last tech entry', (w) => {
    assert.equal(w.out.status, 0, w.out.stderr);
    const names = [...w.out.stdout.matchAll(/<span class="fl-name">([^<]+)</g)].map((m) => m[1]);
    assert.deepEqual(names, ['Free One', 'Free Two', 'Paid Tech']);
  });
  s.step('it shows the label {string}', (w, label) => {
    assert.match(w.out.stdout, new RegExp(`Paid Tech</span><span class="fl-ad">${label}</span>`));
    assert.equal([...w.out.stdout.matchAll(/class="fl-ad"/g)].length, 1);
  });
  s.step('its Add button is named {string}', (w, name) => { assert.ok(w.out.stdout.includes(`aria-label="${name}"`), name); });
  s.step('the build stops with {string}', (w, msg) => {
    assert.notEqual(w.out.status, 0);
    assert.match(w.out.stderr, new RegExp(msg));
  });

  s.step('the page {string}', (w, page) => { w.html = readFileSync(join(ROOT, page), 'utf8'); w.links = addLinks(w.html); w.seen = new Set(); });
  s.step('every {string} feed has an Add link to {string} with its address encoded', (w, lang, prefix) => {
    for (const f of LIST.feeds[lang]) {
      const hit = w.links.find(([href, url]) => url === f.url && href === prefix + encodeURIComponent(f.url).replace(/[!'()*]/g, (c) => '%' + c.charCodeAt(0).toString(16).toUpperCase()));
      assert.ok(hit, `${lang}: ${f.name} has no Add link to ${prefix}`);
      w.seen.add(f.url);
    }
  });
  s.step('every Add link has a name of its own', (w) => {
    const names = [...w.html.matchAll(/<a [^>]*data-add="[^"]*" aria-label="([^"]+)"/g)].map((m) => m[1]);
    assert.equal(names.length, w.links.length);
    assert.deepEqual(names.filter((n, i) => names.indexOf(n) !== i), [], 'two Add links share a name');
  });
  s.step('it has no other Add links', (w) => {
    assert.deepEqual(w.links.map(([, url]) => url).filter((u) => !w.seen.has(u)), []);
  });
});
