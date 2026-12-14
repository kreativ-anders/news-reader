// End-to-end encrypted sync between two devices (two browser contexts) through the real PHP server.
// Gherkin: gherkin/sync.feature
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test, expect, API, FX, App } from './fixtures.mjs';

test('pair two devices, sync feeds and item states both ways', async ({ app, page, browser }) => {
  // device A: follow a feed, save one item, create a vault
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  await app.go('inbox');
  await app.card('Atom entry one').locator('[data-act="later"]').click();
  await expect(app.badge('later')).toHaveText('1'); // committed before the vault is created
  await app.go('settings');
  await page.locator('#createVault').click();
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await expect(page.locator('#qr')).toHaveCount(0); // INFO: no QR code – a scanned link opens the browser, not the installed app
  await expect(page.locator('#copyLink')).toBeVisible();
  const key = await app.kv('vaultKey');
  expect(key).toMatch(/^[A-Za-z0-9_-]{43}$/);

  // device B: pairing link
  const ctxB = await browser.newContext();
  const pageB = await ctxB.newPage();
  const errorsB = [];
  pageB.on('pageerror', (e) => errorsB.push(e.message));
  const b = new App(pageB);
  await pageB.goto(`${API()}/app/#pair=${key}`);
  await expect(pageB.locator('#dlg')).toBeVisible(); // "Pair this device?" confirmation
  await expect(pageB.locator('#dlg')).toContainText('only pair with a key or link from one of your own devices', { ignoreCase: true });
  await pageB.locator('#dlgOk').click();
  await expect(pageB.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await expect(b.badge('later')).toHaveText('1', { timeout: 15_000 });
  await b.go('feeds');
  await expect(pageB.locator('.feedrow')).toHaveCount(1);
  await expect(pageB.locator('.feedrow .t')).toHaveText('Fixture Atom');

  // B changes something → A sees it after syncing
  await b.go('inbox');
  await expect(b.cards()).toHaveCount(2, { timeout: 15_000 });
  // pairing triggers a feed refresh – wait until the list is stable before clicking
  await expect(pageB.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true', { timeout: 15_000 });
  await b.card('Atom entry three').locator('[data-act="dismissed"]').click();
  await expect(b.cards()).toHaveCount(1);
  // local changes wait ~20 s – leaving the page (hidden) sends them at once
  expect(await b.pending()).toBeGreaterThan(0);
  await pageB.evaluate(() => {
    Object.defineProperty(document, 'visibilityState', { value: 'hidden', configurable: true });
    document.dispatchEvent(new Event('visibilitychange'));
    delete document.visibilityState;
  });
  await expect.poll(() => b.pending(), { timeout: 15_000 }).toBe(0);
  await expect(pageB.locator('#syncPill')).toHaveAttribute('data-state', 'ok');

  await page.locator('#syncPill').click(); // sync now
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', 'ok');
  await app.go('inbox');
  await expect(app.cards()).toHaveCount(1, { timeout: 15_000 });

  // the server only holds ciphertext
  const vaultDir = join(process.env.NR_E2E_API_DIR || '', 'var/sync');
  if (process.env.NR_E2E_API_DIR) {
    const files = readdirSync(vaultDir, { recursive: true }).map(String).filter((f) => f.endsWith('.vault'));
    expect(files.length).toBeGreaterThan(0);
    for (const f of files) {
      const blob = readFileSync(join(vaultDir, f));
      expect(['NRS1', 'NRF1']).toContain(blob.subarray(0, 4).toString());
      expect(blob.includes('atom')).toBe(false);
      expect(blob.includes(key)).toBe(false);
    }
  }

  // unpair B: local only again
  await b.go('settings');
  await pageB.locator('#leaveVault').click();
  await pageB.locator('#dlgOk').click();
  await expect(pageB.locator('#syncPill')).toHaveAttribute('data-state', 'local');
  expect(errorsB).toEqual([]);
  await ctxB.close();
});

test('join with an invalid key shows an error', async ({ app, page }) => {
  await app.open('#settings');
  await page.locator('#joinKey').fill('not-a-key');
  await page.locator('#joinForm button[type="submit"]').click();
  await expect(page.locator('#syncResult .err')).toBeVisible();
  await expect(page.locator('#joinKey')).toHaveAttribute('aria-invalid', 'true');
  await expect(page.locator('#joinKey')).toBeFocused();
});

test('copy the sync key on one device, paste it on another', async ({ app, page, browser }) => {
  await page.context().grantPermissions(['clipboard-read', 'clipboard-write']);
  await app.open('#settings');
  await page.locator('#createVault').click();
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await page.locator('#copyLink').click();
  await expect(page.locator('#toast')).toContainText('Sync key copied');
  const link = await page.evaluate(() => navigator.clipboard.readText());
  expect(link).toBe(await app.kv('vaultKey')); // INFO: the bare key – no custom server to carry along

  const ctxB = await browser.newContext({ permissions: ['clipboard-read', 'clipboard-write'] });
  const pageB = await ctxB.newPage();
  await pageB.goto(`${API()}/app/#settings`);
  await pageB.evaluate((text) => navigator.clipboard.writeText(text), link);
  await pageB.locator('#pasteKey').click();
  await expect(pageB.locator('#joinKey')).toHaveValue(link);
  await expect(pageB.locator('#dlg')).toBeVisible();
  await pageB.locator('#dlgOk').click();
  await expect(pageB.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await ctxB.close();
});

test('with a custom server the copied sync key is the link that carries it', async ({ app, page }) => {
  await page.context().grantPermissions(['clipboard-read', 'clipboard-write']);
  await app.open('#settings');
  await page.locator('#serverUrl').fill(`${API()}/`);
  await page.locator('#serverForm button[type="submit"]').click();
  await page.locator('#createVault').click();
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await page.locator('#copyLink').click();
  await expect(page.locator('#toast')).toContainText('Sync key copied');
  const text = await page.evaluate(() => navigator.clipboard.readText());
  const p = new URLSearchParams(new URL(text).hash.slice(1));
  expect(p.get('pair')).toBe(await app.kv('vaultKey'));
  expect(p.get('server')).toBe(`${API()}/`);
});

test('paste with a denied clipboard asks to paste by hand', async ({ app, page }) => {
  await app.open('#settings');
  await page.evaluate(() => { navigator.clipboard.readText = () => Promise.reject(new DOMException('denied', 'NotAllowedError')); });
  await page.locator('#pasteKey').click();
  await expect(page.locator('#syncResult')).toHaveText('Couldn’t read the clipboard – paste the key into the field yourself.');
  await expect(page.locator('#joinKey')).toBeFocused();
});

test('unreachable sync server is reported, not thrown', async ({ app, page }) => {
  await app.open('#settings');
  await page.locator('#serverUrl').fill('https://127.0.0.1:59999/');
  await page.locator('#serverForm button[type="submit"]').click();
  await page.locator('#createVault').click();
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', /unreachable|error/, { timeout: 25_000 });
});

// INFO: device B checks the source later – it lists nothing any more, the posts come from A through the sync data
test('unsorted posts reach a paired device that the source no longer lists them to', async ({ app, page, browser }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  await app.go('inbox');
  await expect(app.cards()).toHaveCount(3);
  await app.go('settings');
  await page.locator('#createVault').click();
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  const key = await app.kv('vaultKey');

  const ctxB = await browser.newContext();
  await ctxB.route('**/api/collect?**', (route) => route.fulfill({
    status: 200, contentType: 'application/json',
    body: JSON.stringify({ source: { title: 'Fixture Atom', strategy: 'feed' }, entries: [], meta: {} }),
  }));
  const pageB = await ctxB.newPage();
  const b = new App(pageB);
  await pageB.goto(`${API()}/app/#pair=${key}`);
  await pageB.locator('#dlgOk').click();
  await expect(pageB.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await b.go('inbox');
  await expect(b.cards()).toHaveCount(3, { timeout: 15_000 });
  await expect(pageB.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true', { timeout: 15_000 });

  // a decision on B wins over the carried post on A
  await b.card('Atom entry three').locator('[data-act="dismissed"]').click();
  await expect(b.cards()).toHaveCount(2);
  await pageB.locator('#syncPill').click();
  await expect.poll(() => b.pending(), { timeout: 15_000 }).toBe(0);
  await page.locator('#syncPill').click();
  await app.go('inbox');
  await expect(app.cards()).toHaveCount(2, { timeout: 15_000 });
  await ctxB.close();
});

// INFO: issue #10 – the other device sorted everything, this one reloads its lists after the sync. iOS may drop the
//       database connection after a resume; a failed reload must keep the lists instead of showing the first-run screen.
test('a failed reload after a sync keeps feeds and posts on screen', async ({ app, page, browser }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/atom.xml`);
  await app.go('inbox');
  await expect(app.cards()).toHaveCount(3);
  await app.go('settings');
  await page.locator('#createVault').click();
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  const key = await app.kv('vaultKey');

  const ctxB = await browser.newContext();
  const pageB = await ctxB.newPage();
  const b = new App(pageB);
  await pageB.goto(`${API()}/app/#pair=${key}`);
  await pageB.locator('#dlgOk').click();
  await expect(pageB.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await b.go('inbox');
  await expect(b.cards()).toHaveCount(3, { timeout: 15_000 });
  await expect(pageB.locator('#refreshBtn')).not.toHaveAttribute('aria-busy', 'true', { timeout: 15_000 });
  await pageB.locator('#clearInbox').click();
  await expect(b.cards()).toHaveCount(0);
  await pageB.locator('#syncPill').click();
  await expect.poll(() => b.pending(), { timeout: 15_000 }).toBe(0);

  // A: the system drops the database connection while the lists reload after the sync, as iOS does after a resume
  await page.evaluate(() => {
    const transaction = IDBDatabase.prototype.transaction;
    IDBDatabase.prototype.transaction = function (...args) {
      if (!/loadAll/.test(new Error().stack)) return transaction.apply(this, args);
      IDBDatabase.prototype.transaction = transaction;
      this.close();
      return transaction.apply(this, args);
    };
  });
  await app.go('inbox');
  await page.locator('#syncPill').click();
  await expect(page.locator('#syncPill')).toHaveAttribute('data-state', 'ok', { timeout: 15_000 });
  await page.evaluate(() => document.dispatchEvent(new Event('visibilitychange')));
  await expect(page.locator('.onboard')).toHaveCount(0);
  await expect(app.cards()).toHaveCount(0); // sorted on B
  await expect(page.locator('#view .empty')).toBeVisible();
  await app.go('feeds');
  await expect(page.locator('.feedrow')).toHaveCount(1);
  await ctxB.close();
});

// INFO: the settings draw asynchronously – focusing right after go() hit nothing and left the field off-screen
for (const size of [{ width: 1280, height: 720 }, { width: 390, height: 700 }]) {
  test(`Pair and the sync status lead straight to the sync settings (${size.width}px)`, async ({ app, page }) => {
    await page.setViewportSize(size);
    await app.open();
    await page.locator('#startPair').click();
    await expect(page.locator('[data-view="settings"][aria-current="page"]').first()).toBeVisible();
    await expect(page.locator('#joinKey')).toBeFocused();
    await expect(page.locator('#joinKey')).toBeInViewport();
    await page.keyboard.type('typed-right-away');
    await expect(page.locator('#joinKey')).toHaveValue('typed-right-away');

    await app.go('inbox');
    await page.locator('#syncPill').click();
    await expect(page.locator('#createVault')).toBeFocused();
    await expect(page.locator('#createVault')).toBeInViewport();
  });
}
