// Following, refreshing, unfollowing feeds; OPML; share target / bookmarklet.
// Gherkin: gherkin/feeds.feature, gherkin/refresh.feature, gherkin/discover.feature
import { writeFileSync } from 'node:fs';
import { test, expect, API, FX } from './fixtures.mjs';

test('follow a website → discovered feed, entries in the inbox @mobile', async ({ app, page }) => {
  await app.open();
  const result = await app.follow(`${FX()}/blog/`);
  await expect(result.locator('.pill')).toHaveAttribute('title', 'discovered');
  await expect(result).toContainText('Fixture Blog');
  await expect(page.locator('.feedrow')).toHaveCount(1);
  // the row links the address News actually reads, not the page that was entered
  const link = page.locator('.feedrow .u');
  await expect(link).toHaveAttribute('href', `${FX()}/feeds/rss.xml`);
  await expect(link).toHaveAttribute('target', '_blank');
  await expect(link).toHaveAttribute('title', 'Open feed address');
  await app.go('inbox');
  await expect(app.cards()).toHaveCount(4);
  await expect(app.badge('inbox')).toHaveText('4');
  await expect(page).toHaveTitle('(4) News');
  await expect(app.cards().first()).toContainText('Newest post with full text');
});

test('every resolution strategy can be followed', async ({ app, page }) => {
  await app.open();
  for (const [path, strategy] of [['/feeds/atom.xml', 'direct'], ['/guess/', 'guessed'], ['/news/', 'sitemap'], ['/magazine/', 'html-article'], ['/jsonld/', 'html-jsonld'], ['/links/', 'html-links']]) {
    const result = await app.follow(FX() + path);
    await expect(result.locator('.pill'), path).toHaveAttribute('title', strategy);
  }
  await expect(page.locator('.feedrow')).toHaveCount(6);
  await app.go('inbox');
  // /guess/ finds the same Atom feed as /feeds/atom.xml → same entry ids, shown once
  await expect(app.cards()).toHaveCount(3 + 4 + 3 + 3 + 3);
});

test('errors are shown, not thrown', async ({ app, page }) => {
  await app.open();
  await expect((await app.follow(`${FX()}/empty/`)).locator('.err')).toBeVisible();
  await expect((await app.follow(`${FX()}/missing`)).locator('.err')).toHaveAttribute('title', /404/);
  await app.follow(`${FX()}/feeds/rdf.xml`);
  await expect((await app.follow(`${FX()}/feeds/rdf.xml`)).locator('.err')).toBeVisible(); // already following
  await expect(page.locator('.feedrow')).toHaveCount(1);
});

test('a source that turns the collector away says so, not "try again later"', async ({ app, page }) => {
  await app.open();
  const err = (await app.follow(`${FX()}/forbidden`)).locator('.err');
  await expect(err).toHaveText(/doesn’t let News fetch its feed/);
  await expect(err).toHaveAttribute('title', /403/);
  await expect(page.locator('#addUrl')).toHaveAttribute('aria-invalid', 'true');
  await expect((await app.follow(`${FX()}/server-error`)).locator('.err')).toHaveText(/isn’t answering/);
});

test('a server that is briefly down says so, not "the server said no"', async ({ app, page }) => {
  await app.open();
  for (const status of [502, 503, 504]) {
    await page.route('**/api/collect?**', (route) => route.fulfill({ status, contentType: 'text/html', body: '<html><body>Bad Gateway</body></html>' }));
    const err = (await app.follow(`${FX()}/feeds/rdf.xml`)).locator('.err');
    await expect(err).toHaveText(/briefly unavailable/);
    await expect(err).toHaveAttribute('title', new RegExp(String(status)));
    await page.unroute('**/api/collect?**');
  }
});

test('refresh, rename and unfollow a feed', async ({ app, page }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rdf.xml`);
  const row = page.locator('.feedrow').first();
  await row.locator('[data-feed-act="refresh"]').click();
  await expect(row.locator('.pill')).toHaveAttribute('title', 'direct');

  await row.locator('[data-feed-act="rename"]').click();
  await page.locator('#askIn').fill('Renamed feed');
  await page.locator('#dlgOk').click();
  await expect(row.locator('.t')).toHaveText('Renamed feed');

  await row.locator('[data-feed-act="remove"]').click();
  await page.locator('#dlgOk').click();
  await expect(page.locator('.feedrow')).toHaveCount(0);
  await app.go('inbox');
  await expect(app.cards()).toHaveCount(0);
});

test('refresh all (r) keeps entries and states', async ({ app, page }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  await app.go('inbox');
  await app.card('Atom entry three').locator('[data-act="later"]').click();
  await page.keyboard.press('r');
  await expect(page.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true');
  await expect(app.cards()).toHaveCount(2);
  await expect(app.badge('later')).toHaveText('1');
});

test('refresh buttons pause for a minute after a manual refresh – no repeated requests', async ({ app, page }) => {
  await page.clock.install();
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  let calls = 0;
  await page.route('**/api/collect?**', (route) => { calls++; return route.continue(); });
  const btn = page.locator('#refreshBtn');
  await btn.click();
  await expect(btn).not.toHaveAttribute('aria-busy', 'true');
  expect(calls).toBe(1);
  await expect(btn).toHaveAttribute('aria-disabled', 'true');
  await expect(btn).toHaveAttribute('title', 'Just checked – you can check again in a minute');
  // aria-disabled keeps the button focusable; Playwright treats it as disabled, so the click is forced
  await btn.click({ force: true });
  await expect(btn).toBeFocused();
  await page.keyboard.press('r');
  await expect(app.toast()).toContainText('Just checked');
  expect(calls).toBe(1);

  // one feed has its own pause
  await app.go('feeds');
  const one = page.locator('.feedrow [data-feed-act="refresh"]');
  await one.click();
  await expect.poll(() => calls).toBe(2);
  await expect(one).toHaveAttribute('aria-disabled', 'true');
  await one.click({ force: true });
  await expect(app.toast()).toContainText('Just checked');
  expect(calls).toBe(2);

  await page.clock.fastForward(61_000);
  await expect(btn).not.toHaveAttribute('aria-disabled');
  await expect(one).not.toHaveAttribute('aria-disabled');
  await expect(one).toHaveAttribute('title', 'Refresh');
  await page.keyboard.press('r');
  await expect.poll(() => calls).toBe(3);
});

// INFO: plays iOS after a stay in the background – the app's storage connection is still there but never answers
const deadStorage = (page) => page.addInitScript(() => {
  window.conns = [];
  const open = IDBFactory.prototype.open;
  IDBFactory.prototype.open = function (...a) {
    const req = open.apply(this, a);
    req.addEventListener('success', () => window.conns.push(req.result));
    return req;
  };
  const hang = new Proxy(function () {}, { get: (_, k) => (k === 'then' ? undefined : hang), apply: () => hang, set: () => true });
  window.killStorage = () => window.conns.splice(0).forEach((c) => { c.transaction = () => hang; });
});

test('storage that stops answering ends the refresh, clears the header and recovers', async ({ app, page }) => {
  await deadStorage(page);
  await page.clock.install();
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  await page.evaluate(() => window.killStorage());
  const btn = page.locator('#refreshBtn');
  await btn.click();
  await expect(page.locator('#pulse')).toHaveText('Looking for new posts…');
  await expect(btn).toHaveAttribute('aria-busy', 'true');
  // the storage gives up after 20 seconds and the next call gets a fresh connection
  await page.clock.fastForward(21_000);
  await expect(page.locator('#pulse')).toBeHidden();
  await expect(page.locator('#progress')).toBeHidden();
  await expect(btn).not.toHaveAttribute('aria-busy', 'true');
  await expect(app.toast()).toContainText('1 feed couldn’t be refreshed');
  await page.clock.fastForward(61_000);
  await btn.click();
  await expect(app.toast()).toContainText('Checked –');
  expect(await app.kv('lastRefresh')).toBeGreaterThan(0);
});

test('a refresh whose last step fails does not stay busy', async ({ app, page }) => {
  await page.addInitScript(() => {
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function (v, ...a) {
      if (window.failLastRefresh && v?.k === 'lastRefresh') throw new DOMException('Internal error.', 'UnknownError');
      return put.call(this, v, ...a);
    };
  });
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  await page.evaluate(() => { window.failLastRefresh = true; });
  await page.locator('#refreshBtn').click();
  await expect(app.toast()).toContainText('can’t reach the storage');
  await expect(page.locator('#pulse')).toBeHidden();
  await expect(page.locator('#progress')).toBeHidden();
  await expect(page.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true');
});

test('returning to the app opens a fresh storage connection – the one from before may be dead', async ({ app, page }) => {
  await deadStorage(page);
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  await app.go('inbox');
  await page.evaluate(() => { window.killStorage(); document.dispatchEvent(new Event('visibilitychange')); });
  // the return refreshes (the last refresh lies more than 15 minutes back) – within moments, not after a stall
  await expect(page.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true', { timeout: 3_000 });
  expect(await app.kv('lastRefresh')).toBeGreaterThan(0);
  await page.locator('#refreshBtn').click();
  await expect(app.toast()).toContainText('Checked –');
  await expect(app.cards()).toHaveCount(3);
});

test('opening the app looks for new posts on its own and says so in the header', async ({ app, page }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  const calls = [];
  let release;
  const hold = new Promise((r) => { release = r; });
  await page.route('**/api/collect?**', async (route) => { calls.push(route.request().url()); await hold; return route.continue(); });
  await app.ageFetches(4 * 3600e3);
  await page.reload();
  await expect(page.locator('#pulse')).toHaveText('Looking for new posts…');
  await expect(page.locator('#progress')).toBeVisible();
  await expect(page.locator('#refreshBtn')).toHaveAttribute('aria-busy', 'true');
  expect(calls).toHaveLength(1);
  expect(calls[0]).toContain('refresh=1');
  release();
  await expect(page.locator('#pulse')).toHaveText(/^Checked – /);
  await expect(page.locator('#progress')).toBeHidden();
  await expect(app.toast()).toBeHidden();
  await expect(page.locator('#pulse')).toBeHidden({ timeout: 6_000 });

  // within 15 minutes a new start only says when it last checked
  await page.reload();
  await expect(page.locator('#pulse')).toContainText('Last checked');
  expect(calls).toHaveLength(1);
});

test('a source that turns the server away is fetched from the device – same entries after a refresh', async ({ app, page }) => {
  // INFO: the server answers for https://blocked.example/ as it does for the fixture's blocked root (403 + clientTry);
  //       the site itself is played by routes: its root refuses, its WordPress API answers browsers (CORS)
  const real = await (await fetch(`${API()}/api/collect?url=${encodeURIComponent(FX() + '/')}`)).json();
  const clientTry = real.error.clientTry.map((u) => u.replace(FX(), 'https://blocked.example'));
  await page.route('**/api/collect?**', (route) => {
    const req = route.request();
    if (req.method() !== 'GET' || !decodeURIComponent(req.url()).includes('url=https://blocked.example/')) return route.continue();
    return route.fulfill({ status: 422, contentType: 'application/json', body: JSON.stringify({ error: { ...real.error, clientTry } }) });
  });
  const posted = [];
  await page.route('https://blocked.example/**', async (route) => {
    const cors = { 'access-control-allow-origin': '*' };
    const req = route.request();
    posted.push({ url: req.url(), cookie: req.headers().cookie, referer: req.headers().referer });
    if (!req.url().includes('/wp-json/')) return route.fulfill({ status: 403, headers: cors, body: 'bot wall' });
    return route.fulfill({ status: 200, headers: cors, contentType: 'application/json', body: await (await fetch(`${FX()}/wp-json/wp/v2/posts`)).text() });
  });

  await app.open();
  const result = await app.follow('https://blocked.example/');
  await expect(result.locator('.pill')).toHaveAttribute('title', 'client');
  await expect(result.locator('.pill')).toHaveText('from your device');
  expect(posted.map((p) => p.url)).toEqual(clientTry);
  expect(posted.every((p) => !p.cookie && !p.referer)).toBe(true);
  await app.go('inbox');
  await expect(app.cards()).toHaveCount(3);
  await expect(app.cards().first()).toContainText('WordPress – newest post');
  const ids = await page.evaluate(() => [...document.querySelectorAll('#view .card')].map((c) => c.dataset.id));

  await page.keyboard.press('r');
  await expect(app.toast()).toBeVisible();
  await expect(app.cards()).toHaveCount(3);
  expect(await page.evaluate(() => [...document.querySelectorAll('#view .card')].map((c) => c.dataset.id))).toEqual(ids);
  expect(Object.values(await app.kv('fetchState'))[0]).toMatchObject({ ok: true, strategy: 'client' });
});

test('opening the app leaves feeds alone that were checked recently for how often they post; Refresh checks all', async ({ app, page }) => {
  await app.open();
  for (const f of ['rss.xml', 'atom.xml']) await app.follow(`${FX()}/feeds/${f}`);
  await app.go('inbox');
  const calls = [];
  await page.route('**/api/collect?**', (route) => { calls.push(decodeURIComponent(route.request().url())); return route.continue(); });
  // INFO: fetched 1 h ago – below the 3-hour wait of feeds posting once a day or less
  await app.ageFetches(3600e3);
  await page.reload();
  await expect.poll(() => app.kv('lastRefresh')).toBeGreaterThan(0);
  await expect(page.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true');
  expect(calls).toEqual([]);

  await page.keyboard.press('r');
  await expect.poll(() => calls.length).toBe(2);
});

test('refresh: at most four fetches at once; a feed turned away with BUSY is fetched again after Retry-After', async ({ app, page }) => {
  await app.open();
  for (const f of ['rdf.xml', 'atom.xml', 'rss.xml', 'long.xml', 'quiet.xml']) await app.follow(`${FX()}/feeds/${f}`);
  let open = 0, most = 0, atom = 0;
  await page.route('**/api/collect?**', async (route) => {
    if (decodeURIComponent(route.request().url()).includes('/feeds/atom.xml') && !atom++) {
      return route.fulfill({ status: 503, headers: { 'Retry-After': '1' }, contentType: 'application/json', body: JSON.stringify({ error: { code: 'BUSY', message: 'Too many upstream fetches are running – try again shortly.' } }) });
    }
    most = Math.max(most, ++open);
    await new Promise((r) => setTimeout(r, 200));
    try { await route.continue(); } finally { open--; }
  });
  await page.keyboard.press('r');
  await expect(app.toast()).toContainText('1 feed will be checked again');
  await expect.poll(() => atom, { timeout: 10_000 }).toBe(2);
  await expect.poll(async () => Object.values(await app.kv('fetchState')).every((st) => st.ok && !st.retry)).toBe(true);
  expect(most).toBeGreaterThan(2);
  expect(most).toBeLessThanOrEqual(4);
});

test('new posts show up while slower feeds are still loading', async ({ app, page }) => {
  await app.open();
  for (const f of ['rss.xml', 'atom.xml']) await app.follow(`${FX()}/feeds/${f}`);
  const real = await (await fetch(`${API()}/api/collect?url=${encodeURIComponent(FX() + '/feeds/rss.xml')}`)).json();
  const post = { ...real.entries[0], id: 'f'.repeat(64), title: 'Brand new post', url: `${FX()}/brand-new`, publishedAt: new Date().toISOString().slice(0, 19) + 'Z' };
  let release;
  const hold = new Promise((r) => { release = r; });
  await page.route('**/api/collect?**', async (route) => {
    const url = decodeURIComponent(route.request().url());
    if (url.includes('/feeds/atom.xml')) { await hold; return route.continue(); }
    return route.fulfill({ contentType: 'application/json', body: JSON.stringify({ ...real, entries: [post, ...real.entries] }) });
  });
  await app.go('inbox');
  await page.keyboard.press('r');
  await expect(app.card('Brand new post')).toBeVisible();
  await expect(page.locator('#refreshBtn')).toHaveAttribute('aria-busy', 'true');
  release();
  await expect(page.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true');
});

test('a refresh keeps the cards that did not change instead of drawing them again', async ({ app, page }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rss.xml`);
  const real = await (await fetch(`${API()}/api/collect?url=${encodeURIComponent(FX() + '/feeds/rss.xml')}`)).json();
  const post = { ...real.entries[0], id: 'e'.repeat(64), image: null, title: 'Fresh post', url: `${FX()}/fresh`, publishedAt: new Date().toISOString().slice(0, 19) + 'Z' };
  await page.route('**/api/collect?**', (route) => route.fulfill({ contentType: 'application/json', body: JSON.stringify({ ...real, entries: [post, ...real.entries] }) }));
  await app.go('inbox');
  const before = await app.cards().count();
  await page.evaluate(() => document.querySelectorAll('#view .card').forEach((c) => { c.kept = true; }));
  await page.keyboard.press('r');
  await expect(app.card('Fresh post')).toBeVisible();
  await expect(page.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true');
  const kept = await page.evaluate(() => [...document.querySelectorAll('#view .card')].map((c) => !!c.kept));
  expect(kept.filter(Boolean)).toHaveLength(before);
  expect(kept[0]).toBe(false);
});

test('OPML export and import', async ({ app, page, browser }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rdf.xml`);
  await app.follow(`${FX()}/feeds/atom.xml`);
  const [download] = await Promise.all([page.waitForEvent('download'), page.locator('#opmlOut').click()]);
  const path = await download.path();

  const ctx = await browser.newContext();
  const other = await ctx.newPage();
  const errors = [];
  other.on('pageerror', (e) => errors.push(e.message));
  await other.goto(`${API()}/app/#feeds`);
  await expect(other.locator('#opmlPick')).toBeVisible();
  await other.locator('#opmlIn').setInputFiles(path);
  await expect(other.locator('.feedrow')).toHaveCount(2, { timeout: 15_000 });
  await expect(other.locator('#opmlResult')).not.toBeEmpty();
  expect(errors).toEqual([]);
  await ctx.close();
});

test('OPML import still works when the view is redrawn while the file picker is open', async ({ app, page }) => {
  await app.open();
  const path = test.info().outputPath('feeds.opml');
  writeFileSync(path, `<opml version="2.0"><body><outline type="rss" xmlUrl="${FX()}/feeds/rdf.xml"/></body></opml>`);
  await app.go('feeds');
  const input = await page.locator('#opmlIn').elementHandle();
  await app.go('inbox');
  await app.go('feeds');
  await input.setInputFiles(path);
  await expect(page.locator('.feedrow')).toHaveCount(1, { timeout: 15_000 });
});

test('share target / bookmarklet prefill the follow form', async ({ app, page }) => {
  const shared = `${FX()}/blog/`;
  await app.open(`?add=${encodeURIComponent(shared)}`);
  await expect(page.locator('[data-view="feeds"][aria-current="page"]').first()).toBeVisible();
  await expect(page.locator('#addUrl')).toHaveValue(shared);
  expect(page.url()).not.toContain('add='); // cleaned from the address bar

  await app.open(`?text=${encodeURIComponent(`Look at ${shared} please`)}`);
  await expect(page.locator('#addUrl')).toHaveValue(shared);

  // INFO: a click on the bookmarklet stays on the page (the fixture fails on any CSP report from an inline handler)
  const before = page.url();
  await page.locator('[data-bookmarklet]').click();
  await expect(page.locator('[data-view="feeds"][aria-current="page"]').first()).toBeVisible();
  expect(page.url()).toBe(before);
});

test('a saved copy says whether the source failed or was just not asked, and how old it is', async ({ app, page }) => {
  await page.clock.install();
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  const real = await (await fetch(`${API()}/api/collect?url=${encodeURIComponent(FX() + '/feeds/atom.xml')}`)).json();
  let lastError = { code: 'UPSTREAM_HTTP_ERROR', message: 'The source returned HTTP 404.', upstreamStatus: 404 };
  await page.route('**/api/collect?**', (route) => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ ...real, meta: { ...real.meta, cached: true, stale: true, cachedAt: new Date(Date.now() - 3 * 3600e3).toISOString(), ...(lastError && { lastError }) } }),
  }));
  const row = page.locator('.feedrow').first();
  await row.locator('[data-feed-act="refresh"]').click();
  await expect(row.locator('.err')).toHaveText('· source answered with error 404');
  await expect(row.locator('.err')).toHaveAttribute('title', /HTTP 404/);
  await expect(row).toContainText(/· showing the copy from 3 h/);

  lastError = null;
  await page.clock.fastForward(61_000);
  await row.locator('[data-feed-act="refresh"]').click();
  await expect(row).toContainText('· not refreshed this time');
  await expect(row.locator('.err')).toHaveCount(0);
  await expect(row).toContainText(/· showing the copy from 3 h/);
});

test('backup reminder comes after four months with changed feeds, and an export resets it', async ({ app, page }) => {
  const t0 = Date.parse('2027-01-10T09:00:00Z');
  const day = 864e5;
  await page.clock.setFixedTime(t0);
  await app.open();
  await app.follow(`${FX()}/feeds/rdf.xml`);
  const dlg = page.locator('#dlg');
  await page.clock.setFixedTime(t0 + 119 * day);
  await app.open('#feeds');
  await expect(page.locator('.feedrow')).toHaveCount(1);
  await expect(dlg).not.toBeVisible();

  await page.clock.setFixedTime(t0 + 121 * day);
  await app.open();
  await expect(dlg).toBeVisible();
  await expect(dlg).toContainText('Back up your feeds?');
  await expect(page.locator('#dlgCancel')).toHaveText('Later');
  const [download] = await Promise.all([page.waitForEvent('download'), page.locator('#dlgOk').click()]);
  expect(download.suggestedFilename()).toMatch(/\.opml$/);
  await expect(dlg).not.toBeVisible();
  await expect.poll(async () => (await app.kv('backup'))?.at).toBe(t0 + 121 * day);

  await page.clock.setFixedTime(t0 + 400 * day);
  await app.open();
  await expect.poll(() => page.evaluate(() => document.documentElement.dataset.backupChecked)).toBe('1');
  await expect(dlg).not.toBeVisible();
});

test('backup reminder: "Later" waits a month, Settings can switch it off', async ({ app, page }) => {
  const t0 = Date.parse('2027-01-10T09:00:00Z');
  const day = 864e5;
  await page.clock.setFixedTime(t0);
  await app.open();
  await app.follow(`${FX()}/feeds/rdf.xml`);
  const dlg = page.locator('#dlg');
  await page.clock.setFixedTime(t0 + 121 * day);
  await app.open();
  await expect(dlg).toBeVisible();
  await page.locator('#dlgCancel').click();
  await expect(dlg).not.toBeVisible();
  await expect(page.locator('#view h1')).toBeFocused();
  await expect.poll(async () => (await app.kv('backup'))?.snooze).toBe(t0 + 151 * day);

  await page.clock.setFixedTime(t0 + 140 * day);
  await app.open();
  await expect.poll(() => page.evaluate(() => document.documentElement.dataset.backupChecked)).toBe('1');
  await expect(dlg).not.toBeVisible();

  await app.go('settings');
  await page.locator('#backupSel').selectOption('off');
  await page.clock.setFixedTime(t0 + 160 * day);
  await app.open();
  await expect.poll(() => page.evaluate(() => document.documentElement.dataset.backupChecked)).toBe('1');
  await expect(dlg).not.toBeVisible();

  await page.evaluate(() => localStorage.removeItem('news.backupReminder'));
  await app.open();
  await expect(dlg).toBeVisible();
});

test('a shared feed that is already followed is named right away and never added twice', async ({ app, page }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rdf.xml`);
  await app.follow(`${FX()}/guess/`); // a page that resolves to /guess/feed
  await expect(page.locator('.feedrow')).toHaveCount(2);
  for (const feed of [`${FX()}/feeds/rdf.xml`, `${FX()}/guess/feed`]) {
    await page.goto(`${API()}/app/?add=${encodeURIComponent(feed)}`);
    await expect(page.locator('#addUrl')).toHaveValue(feed);
    await expect(page.locator('#addResult')).toHaveText('You already follow this one.');
    await page.locator('#addForm button[type="submit"]').click();
    await expect(page.locator('#addResult .err')).toBeVisible();
    await expect(page.locator('.feedrow')).toHaveCount(2);
  }
  await page.goto(`${API()}/app/?add=${encodeURIComponent(`${FX()}/feeds/rss.xml`)}`);
  await expect(page.locator('#addResult')).toHaveText('Link received – tap Follow to subscribe.');
});
