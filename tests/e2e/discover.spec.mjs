// "Discover feeds" (feeds.html): curated list per language, Add into the app, bookmark, paid ad request by e-mail, links to the page.
// Gherkin: gherkin/discover.feature
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test, expect, API } from './fixtures.mjs';

const LIST = JSON.parse(readFileSync(join(import.meta.dirname, '..', '..', 'tools', 'discover-feeds.json'), 'utf8'));

test('each language lists the sources of its country by topic, English the global ones @mobile', async ({ page }) => {
  await page.goto(API() + '/de/feeds.html');
  await expect(page.locator('h1')).toHaveText('Feeds entdecken');
  await expect(page.locator('main')).toContainText('Quellen aus Deutschland');
  await expect(page.locator('nav.jump a')).toHaveText(['Nachrichten', 'Politik', 'Sport', 'Tech', 'YouTube']);
  await expect(page.locator('#cat-news + .feedlist li').first()).toContainText(LIST.feeds.de.find((f) => f.cat === 'news').name);
  await expect(page.locator('a[data-add]')).toHaveCount(LIST.feeds.de.length);
  await expect(page.locator('main')).not.toContainText(LIST.feeds.en[0].name);
  await expect(page.locator('.checked time')).toHaveAttribute('datetime', LIST.checked);
  await expect(page.locator('.checked')).toContainText('als „Anzeige“ markiert');
  await expect(page.locator('#ad + p')).toContainText('bezahlte Anzeige');
  await expect(page.locator('main')).toContainText('im Menü deines Browsers ein');
  await page.goto(API() + '/feeds.html');
  await expect(page.locator('main')).toContainText('from around the world');
  await expect(page.locator('nav.jump a')).toHaveText(['News', 'Politics', 'Sport', 'Tech', 'YouTube']);
  await expect(page.locator('a[data-add]')).toHaveCount(LIST.feeds.en.length);
});

test('the main navigation stays in place and marks Discover feeds as current @mobile', async ({ page }) => {
  await page.goto(API() + '/de/feeds.html');
  const nav = page.locator('header nav');
  await expect(nav.getByRole('link')).toHaveText(['News Reader', 'Reader', 'Feeds entdecken', 'Sync', 'Collector', 'Selbst hosten', 'FAQ', 'News öffnen']);
  await expect(nav.locator('[aria-current="page"]')).toHaveAttribute('href', './feeds.html');
  await nav.getByRole('link', { name: 'FAQ' }).click();
  await expect(page).toHaveURL(/\/de\/#faq$/);
});

test('Add opens the app in the page language with the feed filled in, nothing followed yet', async ({ page }) => {
  const feed = LIST.feeds.de.find((f) => f.cat === 'youtube');
  await page.goto(API() + '/de/feeds.html');
  await page.getByRole('link', { name: `${feed.name} (YouTube) zu News hinzufügen`, exact: true }).click();
  await expect(page).toHaveURL(/\/app\/$/);
  await expect(page.locator('#addUrl')).toHaveValue(feed.url);
  await expect(page.locator('#addUrl')).toBeFocused();
  await expect(page.locator('html')).toHaveAttribute('lang', 'de');
  await expect(page.locator('.feedrow')).toHaveCount(0);
});

test('the bookmark points at this server, does nothing on click and can be copied', async ({ page, context }) => {
  await context.grantPermissions(['clipboard-read', 'clipboard-write']);
  await page.goto(API() + '/feeds.html');
  const bm = page.locator('[data-bookmarklet]');
  await expect(bm).toHaveAttribute('href', `javascript:location.href=${JSON.stringify(API() + '/app/?add=')}+encodeURIComponent(location.href)`);
  await bm.click();
  await expect(page).toHaveURL(/\/feeds\.html$/);
  await page.getByRole('button', { name: 'Copy the bookmark' }).click();
  await expect(page.locator('#bmResult')).toHaveText(/^Copied\./);
  expect(await page.evaluate(() => navigator.clipboard.readText())).toBe(await bm.getAttribute('href'));
});

test('Ask about an ad opens a prefilled e-mail in the page language; the address is not in the source', async ({ page, request }) => {
  const source = await (await request.get(API() + '/fr/feeds.html')).text();
  expect(source).not.toContain('news-reader@kreativ-anders.de');
  expect(source).toMatch(/<a [^>]*href="\.\/imprint\.html"[^>]*data-mail="news-reader"/);
  await page.goto(API() + '/fr/feeds.html');
  const href = await page.getByRole('link', { name: 'Demander une annonce' }).getAttribute('href');
  const mail = new URL(href);
  expect(mail.protocol + mail.pathname).toBe('mailto:news-reader@kreativ-anders.de');
  expect(mail.searchParams.get('subject')).toBe('Annonce sur News Reader');
  const body = mail.searchParams.get('body');
  for (const field of ['Site web :', 'Adresse du flux :', 'Durée :', 'Votre proposition de prix (EUR) :', 'news-reader.app']) expect(body).toContain(field);
  expect(body).toContain('\r\n');
});

test('start page and app lead to the list', async ({ page }) => {
  await page.goto(API() + '/de/');
  for (const where of ['header nav', '#reader', '#faq', 'footer']) {
    await expect(page.locator(`${where} a[href="./feeds.html"]`).first(), where).toBeAttached();
  }
  await page.goto(API() + '/app/');
  await page.evaluate(() => localStorage.setItem('nr.lang', 'de'));
  await page.reload();
  const first = page.locator('.onboard a[data-discover]');
  await expect(first).toHaveText('Feeds entdecken');
  await expect(first).toHaveAttribute('href', '../de/feeds.html');
  await page.locator('.onboard [data-view="feeds"]').click();
  await expect(page.locator('#addForm').locator('xpath=preceding-sibling::p[1]').locator('a[data-discover]')).toHaveAttribute('href', '../de/feeds.html');
});

test('Add and the bookmark count events without the feed', async ({ page }) => {
  await page.addInitScript(() => {
    window.__events = [];
    window.pirsch = (name, opts) => { window.__events.push([name, opts.meta]); return Promise.resolve(); };
  });
  await page.goto(API() + '/de/feeds.html');
  await page.evaluate(() => document.addEventListener('click', (e) => { if (e.target.closest('a[data-add]')) e.preventDefault(); }));
  await page.locator('#cat-sport + .feedlist a[data-add]').first().click();
  await page.locator('[data-bm-copy]').click();
  const events = () => page.evaluate(() => window.__events);
  await expect.poll(events).toContainEqual(['Add feed', { lang: 'de', category: 'sport' }]);
  await expect.poll(events).toContainEqual(['Bookmark', { lang: 'de', way: 'copy' }]);
});
