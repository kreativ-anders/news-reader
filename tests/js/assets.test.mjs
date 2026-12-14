// Files the browser needs: service worker shell, manifests, icons, versions.
// Gherkin: gherkin/offline.feature
import assert from 'node:assert/strict';
import { existsSync, readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { compileFunction } from 'node:vm';
import { ROOT } from '../support/servers.mjs';

const read = (p) => readFileSync(join(ROOT, p), 'utf8');
// INFO: compiled with its file name, so the coverage report counts these runs for app/sw.js
const loadSw = (self, caches, fetch = globalThis.fetch) => compileFunction(read('app/sw.js'), ['self', 'caches', 'fetch'], { filename: join(ROOT, 'app/sw.js') })(self, caches, fetch);

test('service worker: every app-shell file exists (a missing file breaks install → no offline mode)', () => {
  const sw = read('app/sw.js');
  const shell = JSON.parse(sw.match(/const SHELL = (\[[\s\S]*?\]);/)[1].replace(/'/g, '"').replace(/,\s*\]/, ']'));
  assert.ok(shell.length > 10);
  for (const f of shell) {
    const p = f === './' ? 'app/index.html' : `app/${f}`;
    assert.ok(existsSync(join(ROOT, p)), `sw.js SHELL: ${f} does not exist`);
  }
  for (const f of readdirSync(join(ROOT, 'app/js')).filter((n) => n.endsWith('.js'))) {
    assert.ok(shell.includes(`js/${f}`), `app/js/${f} is not cached for offline use`);
  }
});

test('service worker cache version follows the app version', () => {
  const app = read('app/js/app.js').match(/(?:export )?const VERSION = '([^']+)'/)[1];
  const sw = read('app/sw.js').match(/const VERSION = 'news-([^']+)'/)[1];
  assert.equal(sw, app, 'bump VERSION in app/sw.js together with app/js/app.js');
});

test('service worker: the API is never answered from the cache, also when the app is served at the root', () => {
  const answered = (scope, path) => {
    const on = {};
    const self = { addEventListener: (type, fn) => { on[type] = fn; }, registration: { scope } };
    loadSw(self, { open: () => new Promise(() => {}) });
    let hit = false;
    on.fetch({ request: { method: 'GET', mode: 'cors', url: new URL(path, scope).href }, respondWith: () => { hit = true; } });
    return hit;
  };
  for (const scope of ['https://example.test/', 'https://example.test/app/', 'https://example.test/sub/']) {
    assert.equal(answered(scope, new URL('../api/sync', scope).pathname), false, `${scope}: /api/sync must go to the network`);
    assert.equal(answered(scope, new URL('../api/collect?url=x', scope).pathname + '?url=x'), false, `${scope}: /api/collect must go to the network`);
    assert.equal(answered(scope, 'app.css'), true, `${scope}: shell files still come from the cache`);
  }
});

// INFO: runs sw.js with stand-ins for the cache and the network and returns what the fetch handler answers
const swAnswer = async ({ cache, open, net, mode = 'navigate', path = '' }) => {
  const scope = 'https://example.test/app/';
  const on = {};
  const self = { addEventListener: (type, fn) => { on[type] = fn; }, registration: { scope } };
  const caches = { open: open || (async () => cache) };
  const fetch = async () => { if (net instanceof Error) throw net; return net; };
  loadSw(self, caches, fetch);
  let answer;
  on.fetch({ request: { method: 'GET', mode, url: scope + path }, respondWith: (p) => { answer = p; } });
  return answer;
};
// INFO: same-origin answers are 'basic' in a browser, Node's Response says 'default'
const page = (body, redirected = false) => Object.defineProperties(
  new Response(body, { status: 200, headers: { 'content-type': 'text/html' } }),
  { type: { value: 'basic' }, redirected: { value: redirected } },
);

test('service worker: an unreadable cache falls back to the server instead of a browser error', async () => {
  const net = page('from server');
  for (const broken of [
    { open: async () => { throw new Error('storage gone'); } },
    { cache: { match: async () => { throw new Error('corrupt'); }, put: async () => {} } },
  ]) {
    const res = await swAnswer({ ...broken, net });
    assert.equal(await res.clone().text(), 'from server');
  }
  const res = await swAnswer({ open: async () => { throw new Error('storage gone'); }, net: new TypeError('offline') });
  assert.equal(res.status, 503, 'no cache and no network still answers instead of failing');
});

test('service worker: a forwarded copy is handed out clean and never stored', async () => {
  const stored = [];
  const forwarded = page('cached shell', true);
  const cache = { match: async () => forwarded, put: async (k, r) => { stored.push(r); } };
  const res = await swAnswer({ cache, net: new TypeError('offline') });
  assert.equal(res.redirected, false, 'Chromium rejects a forwarded answer to a navigation with ERR_FAILED');
  assert.equal(await res.text(), 'cached shell');

  const put = async (k, r) => { stored.push(r); };
  await swAnswer({ cache: { match: async () => undefined, put }, mode: 'cors', path: 'app.css', net: page('new css', true) });
  await new Promise((r) => setTimeout(r));
  assert.equal(stored.length, 0, 'forwarded answers are not stored');
  await swAnswer({ cache: { match: async () => undefined, put }, mode: 'cors', path: 'app.css', net: page('new css') });
  await new Promise((r) => setTimeout(r));
  assert.equal(stored.length, 1, 'plain answers are still stored');
});

test('service worker: a failing cache write does not break the answer', async () => {
  const loose = [];
  const catchLoose = (e) => loose.push(e);
  process.on('unhandledRejection', catchLoose);
  try {
    const cache = { match: async () => undefined, put: async () => { throw new Error('quota'); } };
    const res = await swAnswer({ cache, net: page('from server') });
    assert.equal(await res.text(), 'from server');
    await new Promise((r) => setTimeout(r, 10));
  } finally {
    process.off('unhandledRejection', catchLoose);
  }
  assert.equal(loose.length, 0, 'a full cache must not leave an unhandled error behind');
});

test('service worker: installs even when the cache cannot be opened, but not with a missing shell file', async () => {
  const install = async (caches) => {
    const on = {};
    let skipped = false;
    const self = { addEventListener: (type, fn) => { on[type] = fn; }, registration: { scope: 'https://example.test/app/' }, skipWaiting: () => { skipped = true; } };
    loadSw(self, caches);
    let waiting;
    on.install({ waitUntil: (p) => { waiting = p; } });
    await waiting;
    return skipped;
  };
  // INFO: Chromium with broken storage – a failed install would keep the old worker in charge forever
  assert.equal(await install({ open: async () => { throw new DOMException('Unexpected internal error.', 'UnknownError'); } }), true);
  await assert.rejects(install({ open: async () => ({ addAll: async () => { throw new TypeError('404'); } }) }), 'a missing shell file still fails the install');
});

for (const [file, base] of [['app/manifest.webmanifest', 'app/'], ['site.webmanifest', '']]) {
  test(`${file}: valid, icons exist`, () => {
    const m = JSON.parse(read(file));
    assert.ok(m.name && m.icons?.length, 'name and icons');
    for (const i of m.icons) assert.ok(existsSync(join(ROOT, base, i.src.replace(/^\.?\//, ''))), `icon ${i.src}`);
    if (file.startsWith('app/')) {
      assert.ok(m.start_url && m.display, 'start_url / display');
      assert.ok(m.icons.some((i) => /maskable/.test(i.purpose || '')), 'maskable icon');
      if (m.share_target) assert.ok(m.share_target.action && m.share_target.params, 'share_target');
      // INFO: without it Chromium warns in the console of every page load
      if (m.share_target) assert.ok(m.share_target.enctype, 'share_target.enctype');
    }
  });
}

test('app icon: one design for iOS and Android, opaque where iOS or a mask fills the corners', () => {
  const png = (p) => { const b = readFileSync(join(ROOT, p)); return { w: b.readUInt32BE(16), h: b.readUInt32BE(20), alpha: b[25] === 4 || b[25] === 6, b }; };
  for (const [p, size, opaque] of [['apple-touch-icon.png', 180, true], ['app/icons/maskable-512.png', 512, true], ['icon-192.png', 192, false], ['icon-512.png', 512, false]]) {
    const i = png(p);
    assert.equal(i.w, size, p);
    assert.equal(i.h, size, p);
    if (opaque) assert.ok(!i.alpha, `${p}: no alpha – iOS fills transparency with black`);
  }
  for (const [f, a] of [['apple-touch-icon.png', 'apple-touch-icon-v5.png'], ['icon-192.png'], ['icon-512.png']]) assert.ok(png(f).b.equals(png(`app/icons/${a || f}`).b), `${f}: site and app/icons differ`);
  for (const old of ['apple-touch-icon.png', 'apple-touch-icon-v2.png', 'apple-touch-icon-v3.png', 'apple-touch-icon-v4.png']) assert.ok(!existsSync(join(ROOT, 'app/icons', old)), `app/icons/${old}: touch icon keeps a new name – iOS caches the previous design under the old name`);
  assert.match(read('app/index.html'), /rel="apple-touch-icon" href="icons\/apple-touch-icon-v5\.png"/);
  assert.ok(!existsSync(join(ROOT, 'brand/news-icon-dark.svg')), 'no separate dark app icon – iOS and manifests cannot switch it');
});

test('app/index.html references existing local files', () => {
  const html = read('app/index.html');
  for (const m of html.matchAll(/(?:href|src)="([^"#:]+)"/g)) {
    if (m[1] === './') continue;
    assert.ok(existsSync(join(ROOT, 'app', m[1])), `app/index.html → ${m[1]}`);
  }
});

test('committed config keeps production defaults', () => {
  const cfg = read('src/config.php');
  assert.match(cfg, /const NR_ALLOW_PRIVATE_HOSTS\s*=\s*false;/, 'SSRF protection must be on');
  assert.match(cfg, /const NR_SYNC_ALLOWED_NETS\s*=\s*\[\];/);
  assert.match(cfg, /const NR_CA_BUNDLE\s*=\s*'';/);
});

test('versions: README / config / app agree on format', () => {
  assert.match(read('src/config.php'), /const NR_VERSION\s*=\s*'\d+\.\d+\.\d+';/);
  assert.match(read('app/js/app.js'), /(?:export )?const VERSION = '\d+\.\d+\.\d+';/);
});
