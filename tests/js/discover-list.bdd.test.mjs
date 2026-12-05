// Gherkin: gherkin/executable/discover_list.feature
// Source: tools/discover-feeds.json, tools/build-i18n.php (set_discover), feeds.html
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { runFeature, ROOT } from '../support/gherkin.mjs';

const LIST = JSON.parse(readFileSync(join(ROOT, 'tools/discover-feeds.json'), 'utf8'));
const all = () => Object.entries(LIST.feeds).flatMap(([lang, feeds]) => feeds.map((f) => ({ ...f, lang })));
// INFO: [href, feed address] of every Add link in a block of HTML
const addLinks = (html) => [...html.matchAll(/<a [^>]*href="([^"]*\?add=([^"]*))"[^>]*data-add="[^"]*"/g)].map((m) => [m[1], decodeURIComponent(m[2])]);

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
  s.step('{string} has at least {int} feeds, among them news, sport and YouTube', (w, lang, n) => {
    const feeds = LIST.feeds[lang] || [];
    assert.ok(feeds.length >= n, `${lang}: ${feeds.length} feeds`);
    for (const cat of ['news', 'sport', 'youtube']) assert.ok(feeds.some((f) => f.cat === cat), `${lang}: no ${cat}`);
  });

  s.step('the page {string}', (w, page) => { w.html = readFileSync(join(ROOT, page), 'utf8'); w.links = addLinks(w.html); w.seen = new Set(); });
  s.step('every {string} feed has an Add link to {string} with its address encoded', (w, lang, prefix) => {
    for (const f of LIST.feeds[lang]) {
      const hit = w.links.find(([href, url]) => url === f.url && href === prefix + encodeURIComponent(f.url).replace(/[!'()*]/g, (c) => '%' + c.charCodeAt(0).toString(16).toUpperCase()));
      assert.ok(hit, `${lang}: ${f.name} has no Add link to ${prefix}`);
      w.seen.add(f.url);
    }
  });
  s.step(/^it (has|has no) an English section with every English feed$/, (w, has) => {
    const sec = w.html.match(/<section class="cat" aria-labelledby="cat-english">([\s\S]*?)<\/section>/);
    if (has === 'has no') return assert.equal(sec, null);
    assert.ok(sec, 'English section missing');
    const urls = addLinks(sec[1]).map(([, url]) => url);
    assert.deepEqual(urls, LIST.feeds.en.map((f) => f.url));
    assert.ok(!/<li>/.test(sec[1]) && /<li lang="en">/.test(sec[1]), 'English entries carry lang="en"');
    urls.forEach((u) => w.seen.add(u));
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
