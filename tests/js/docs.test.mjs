// The self-hosting guide is the GitHub wiki, checked out as the wiki/ submodule. It has no review of its own, so
// these checks keep it in line with the code: every setting and error code is named, and links resolve.
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { ROOT } from '../support/servers.mjs';

const read = (p) => readFileSync(join(ROOT, p), 'utf8');
const WIKI_URL = 'https://github.com/kreativ-anders/news-reader/wiki';
const phpFiles = (dir) => readdirSync(join(ROOT, dir)).filter((f) => f.endsWith('.php')).map((f) => read(`${dir}/${f}`));

const hasWiki = existsSync(join(ROOT, 'wiki/Home.md'));
const pages = hasWiki ? readdirSync(join(ROOT, 'wiki')).filter((f) => f.endsWith('.md')) : [];
const wiki = pages.map((f) => read(`wiki/${f}`)).join('\n');
const pageNames = new Set(pages.map((f) => f.slice(0, -3)));

test('the wiki submodule is checked out', () => {
  assert.ok(hasWiki, 'wiki/ is empty – run: git submodule update --init');
});

test('wiki: every NR_* setting in src/config.php is documented', { skip: !hasWiki }, () => {
  const names = [...read('src/config.php').matchAll(/^const (NR_[A-Z0-9_]+)/gm)].map((m) => m[1]);
  assert.ok(names.length > 30);
  const missing = names.filter((n) => !new RegExp(`\\b${n}\\b`).test(wiki));
  assert.deepEqual(missing, [], `add these settings to wiki/Configuration.md: ${missing.join(', ')}`);
});

test('wiki: every server error code is documented', { skip: !hasWiki }, () => {
  const src = [...phpFiles('src'), ...phpFiles('api')].join('\n');
  const codes = new Set([...src.matchAll(/\bnr_err(?:or)?\(\s*'([A-Z][A-Z0-9_]+)'/g), ...src.matchAll(/'code'\s*=>\s*'([A-Z][A-Z0-9_]+)'/g)].map((m) => m[1]));
  assert.ok(codes.size > 20);
  const missing = [...codes].filter((c) => !new RegExp(`\\b${c}\\b`).test(wiki));
  assert.deepEqual(missing, [], `add these error codes to the API pages in wiki/: ${missing.join(', ')}`);
});

test('wiki: links between its pages resolve', { skip: !hasWiki }, () => {
  for (const f of pages) {
    for (const [, target] of read(`wiki/${f}`).matchAll(/\]\(([A-Z][\w-]*)(?:#[\w-]*)?\)/g)) {
      assert.ok(pageNames.has(target), `wiki/${f} links to "${target}", which is no page`);
    }
  }
});

test('links into the wiki from README, site, API docs and llms.txt point to existing pages', { skip: !hasWiki }, () => {
  const files = ['README.md', 'CLAUDE.md', 'llms.txt', 'index.html', 'docs/api/index.html'];
  let seen = 0;
  for (const f of files) {
    for (const [, page] of read(f).matchAll(new RegExp(`${WIKI_URL}(?:/([\\w-]+))?`, 'g'))) {
      seen++;
      if (page) assert.ok(pageNames.has(page), `${f} links to the wiki page "${page}", which does not exist`);
    }
  }
  assert.ok(seen >= 5, 'README, site, API docs and llms.txt should link to the wiki');
});

test('README stays about the app – server setup and API live in the wiki', () => {
  const readme = read('README.md');
  for (const h of ['## Configuration', '## Collector', '## Sync (', '## Security', '## White-label', '## Quick start']) {
    assert.ok(!readme.includes(h), `README.md has "${h}" again – it belongs in the wiki`);
  }
  assert.ok(readme.includes(WIKI_URL), 'README.md links to the self-hosting wiki');
});
