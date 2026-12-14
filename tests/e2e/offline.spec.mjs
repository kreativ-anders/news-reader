// Offline reading: "Later" items are saved as readable copies and open in the reader without network.
// Gherkin: gherkin/offline.feature
import { test, expect, FX } from './fixtures.mjs';

test('later item is saved and opens in the offline reader', async ({ app, page, context }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rss.xml`);
  await app.go('inbox');
  await app.card('Newest post with full text').locator('[data-act="later"]').click();
  await app.card('Second post').locator('[data-act="later"]').click();
  await app.go('later');
  // offline copies: feed full text (no page fetch) and extracted page
  await expect(app.card('Newest post with full text').locator('.offline')).toBeVisible({ timeout: 15_000 });
  await expect(app.card('Second post').locator('.offline')).toBeVisible({ timeout: 15_000 });

  await context.setOffline(true);
  await app.card('Newest post with full text').getByRole('link').click();
  const reader = page.locator('.reader');
  await expect(reader).toBeVisible();
  await expect(reader.locator('h1')).toHaveText('Newest post with full text');
  await expect(reader.locator('.reader-body')).toContainText('full text of the long article');
  await expect(reader.locator('.reader-body script')).toHaveCount(0);

  // closed before the end → stays in Later
  await page.keyboard.press('Escape');
  await expect(reader).toHaveCount(0);
  await expect(app.card('Newest post with full text')).toBeVisible();

  // read to the end → done
  await app.card('Second post').getByRole('link').click();
  await expect(reader).toBeVisible();
  await reader.evaluate((el) => { el.scrollTop = el.scrollHeight; });
  await reader.locator('.reader-x').click();
  await expect(reader).toHaveCount(0);
  await expect(app.card('Second post')).toHaveCount(0);
  await expect(app.badge('later')).toHaveText('1');
  await context.setOffline(false);
});

test('offline changes are kept and the app stays usable', async ({ app, page, context }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rdf.xml`);
  await app.go('inbox');
  await context.setOffline(true);
  await app.card('RDF item one').locator('[data-act="later"]').click();
  await expect(app.badge('later')).toHaveText('1');
  await page.keyboard.press('r'); // refresh while offline must not crash
  await expect(app.toast()).toBeVisible();
  await context.setOffline(false);
});

// INFO: Edge/Chrome can lose their storage while the app runs ("UnknownError: Internal error") – every action then
//       failed without a word (Pair did nothing). Now the app says what happened and offers to reload.
test('lost storage is explained instead of failing silently', async ({ app, page }) => {
  await app.open();
  await page.evaluate(() => {
    const broken = () => { throw new DOMException('Internal error.', 'UnknownError'); };
    IDBDatabase.prototype.transaction = broken;
    indexedDB.open = broken;
  });
  await page.locator('#startPair').click();
  await expect(app.toast()).toContainText('can’t reach the storage of News');
  await expect(app.toast()).toContainText('close the browser completely');
  await expect(app.toast().getByRole('button', { name: 'Reload' })).toBeVisible();
  await app.toast().getByRole('button', { name: 'Reload' }).click();
  await expect(page.locator('.nav [data-view="inbox"]')).toBeVisible();
});

// INFO: a damaged browser profile (Edge: "UnknownError: Internal error" from IndexedDB and CacheStorage, while an
//       InPrivate window worked) could no longer open the storage of News, and the app only blamed private windows.
//       The error screen now resets it in one step – no browser settings needed.
test('damaged storage is reset from the error screen and News starts again', async ({ app, page }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rss.xml`);
  await page.evaluate(() => localStorage.setItem('nr.test.damaged', '1'));
  await page.addInitScript(() => {
    if (!localStorage.getItem('nr.test.damaged')) return;
    // INFO: like the damaged Edge profile: nothing can be opened or deleted from JavaScript
    const broken = () => { throw new DOMException('Internal error.', 'UnknownError'); };
    indexedDB.open = broken;
    indexedDB.deleteDatabase = broken;
    caches.keys = () => Promise.reject(new DOMException('Unexpected internal error.', 'UnknownError'));
  });
  await page.reload();
  await expect(page.locator('#view')).toContainText('News can’t store anything here.');
  await expect(page.locator('#view')).not.toContainText('Private windows often block');
  await page.getByRole('button', { name: 'Reset this device' }).click();
  await expect(page.locator('#dlg')).toContainText('Reset this device?');
  await page.locator('#dlgOk').click();
  // INFO: the empty Inbox appears only after a successful start – the feed followed above is gone with the old data
  await expect(page.locator('#view')).toContainText('Your front page is empty');
  // INFO: only the server's Clear-Site-Data removes localStorage – so the browser itself wiped the storage
  expect(await page.evaluate(() => localStorage.getItem('nr.test.damaged'))).toBeNull();
});

test('the reset can be cancelled', async ({ app, page }) => {
  await page.addInitScript(() => { indexedDB.open = () => { throw new DOMException('Internal error.', 'UnknownError'); }; });
  await app.open();
  await page.getByRole('button', { name: 'Reset this device' }).click();
  await page.locator('#dlg').getByRole('button', { name: 'Cancel' }).click();
  await expect(page.locator('#view')).toContainText('News can’t store anything here.');
});

// INFO: an app served without its API (or an older server) answers the reset without Clear-Site-Data – what
//       JavaScript deletes on its own must then be enough for a fresh start
test('without the server\'s part the reset still starts News fresh', async ({ app, page }) => {
  await app.open();
  await app.follow(`${FX()}/feeds/rss.xml`);
  // INFO: a slow answer, as over a real network – the old page stays alive meanwhile, which also lets the coverage
  //       snapshot taken at the start of the navigation arrive before the page is replaced
  await page.route('**/api/reset', async (r) => {
    await new Promise((done) => setTimeout(done, 500));
    await r.fulfill({ status: 303, headers: { location: '../app/' } });
  });
  await page.evaluate(() => { localStorage.setItem('nr.test.kept', '1'); sessionStorage.setItem('nr.test.breakOnce', '1'); });
  await page.addInitScript(() => {
    if (!sessionStorage.getItem('nr.test.breakOnce')) return;
    sessionStorage.removeItem('nr.test.breakOnce');
    indexedDB.open = () => { throw new DOMException('Internal error.', 'UnknownError'); };
  });
  await page.reload();
  await page.getByRole('button', { name: 'Reset this device' }).click();
  await page.locator('#dlgOk').click();
  await expect(page.locator('#view')).toContainText('Your front page is empty');
  expect(await page.evaluate(() => localStorage.getItem('nr.test.kept')), 'nothing cleared by the server here').toBe('1');
});
