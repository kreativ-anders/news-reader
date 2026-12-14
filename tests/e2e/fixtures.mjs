// Shared E2E fixtures:
//   - every page and the service worker are watched for crashes: uncaught exceptions, unhandled rejections and
//     console errors fail the test (expected HTTP 4xx noise of the Collector is allowed)
//   - with NR_COVERAGE set, the JS coverage of every page goes there (tests/support/coverage.mjs)
//   - `app` helpers to drive the News PWA
import { randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test as base, expect } from '@playwright/test';
import { ROOT } from '../support/servers.mjs';

export const API = () => process.env.NR_E2E_API;
export const FX = () => process.env.NR_E2E_FIXTURES;

const ALLOWED_CONSOLE = [
  /Failed to load resource: the server responded with a status of (4\d\d|50[234])/, // Collector / article errors, PHP down
  /Failed to load resource: net::ERR_(INTERNET_DISCONNECTED|CONNECTION_REFUSED)/, // offline / unreachable-server tests
  /images\.example\.org/,                                                       // fixture thumbnails that do not exist
];

const PIRSCH = 'https://api.pirsch.io/**';

export const test = base.extend({
  // tests stay offline: the Pirsch analytics script is answered with an empty stub, and its URL is recorded
  context: async ({ context }, use) => {
    await context.route(PIRSCH, (route) => route.fulfill({ status: 200, contentType: 'application/javascript', body: '' }));
    await use(context);
  },

  crashes: [async ({ context }, use) => {
    const problems = [];
    // only our own pages (app + site) – articles opened from the fixture "internet" may do what they want
    const ours = (page) => page.url().startsWith(API()) || page.url() === 'about:blank';
    const watch = (page) => {
      page.on('pageerror', (err) => { if (ours(page)) problems.push(`pageerror: ${err.message}\n${err.stack || ''}`); });
      page.on('console', (msg) => {
        if (msg.type() !== 'error' || !ours(page)) return;
        const text = msg.text();
        if (ALLOWED_CONSOLE.some((re) => re.test(text) || re.test(msg.location()?.url || ''))) return;
        problems.push(`console.error: ${text} (${msg.location()?.url || ''})`);
      });
    };
    context.pages().forEach(watch);
    context.on('page', watch);
    // INFO: errors inside the service worker never reach the page's console – it collects them itself and hands
    //       them over at the end (a rejected install or fetch answer once left the app stuck without a test noticing)
    const workers = new Set();
    const watchWorker = (w) => {
      if (!w.url().startsWith(API())) return;
      workers.add(w);
      w.evaluate(() => {
        if (self.nrErrors) return;
        self.nrErrors = [];
        self.addEventListener('error', (e) => self.nrErrors.push(String(e.message)));
        self.addEventListener('unhandledrejection', (e) => self.nrErrors.push(String(e.reason?.stack || e.reason)));
      }).catch(() => {});
    };
    context.serviceWorkers().forEach(watchWorker);
    context.on('serviceworker', watchWorker);
    await use(problems);
    for (const w of workers) {
      for (const err of await w.evaluate(() => self.nrErrors || []).catch(() => [])) problems.push(`service worker: ${err}`);
    }
    expect(problems, 'the page must not crash or log errors').toEqual([]);
  }, { auto: true }],

  // INFO: V8 coverage of the app's own scripts, in the shape NODE_V8_COVERAGE writes, so both merge the same way.
  //       Taken again whenever a page starts to navigate: a navigation, or an answer like Clear-Site-Data, may swap
  //       the renderer process and drop the counts of the old page (seen in CI).
  jsCoverage: [async ({ context }, use, testInfo) => {
    const dir = process.env.NR_COVERAGE;
    if (!dir) return use();
    const dbg = process.env.NR_COVERAGE_DEBUG && /reset/.test(testInfo.title) ? (...a) => console.log('[covdbg]', Date.now() % 100000, ...a) : () => {};
    const result = [];
    const keep = (entries) => {
      for (const e of entries) {
        if (!e.url.startsWith(API() + '/app/')) continue;
        result.push({ url: new URL(new URL(e.url).pathname.slice(1), `file://${ROOT}/`).href, functions: e.functions });
      }
    };
    const sessions = new Map(); // page → CDP session
    const take = (cdp, why = '') => cdp.send('Profiler.takePreciseCoverage').then((r) => { const fn = r.result.flatMap((x) => x.functions).find((f) => f.functionName === 'resetStorage'); dbg('take', why, 'scripts', r.result.length, 'resetStorage', fn ? fn.ranges[0].count : '-'); keep(r.result); }, (e) => dbg('take failed', why, e.message));
    const start = async (page) => {
      const cdp = await context.newCDPSession(page).catch(() => null);
      if (!cdp) return;
      sessions.set(page, cdp);
      const begin = () => cdp.send('Profiler.startPreciseCoverage', { callCount: true, detailed: true }).catch(() => {});
      cdp.on('Page.frameRequestedNavigation', (e) => { dbg('frameRequestedNavigation', e.url); take(cdp, 'requested'); });
      cdp.on('Page.frameStartedNavigating', (e) => { dbg('frameStartedNavigating', e.url, e.navigationType); take(cdp, 'started'); });
      cdp.on('Target.detachedFromTarget', () => dbg('detached'));
      cdp.on('Inspector.targetCrashed', () => dbg('crashed'));
      // INFO: a new renderer process starts without a profiler – keep what was counted, then switch it on again
      cdp.on('Runtime.executionContextCreated', (e) => { dbg('contextCreated', e.context.origin, e.context.auxData?.isDefault); take(cdp, 'ctx').then(begin); });
      await Promise.all([cdp.send('Page.enable'), cdp.send('Profiler.enable'), cdp.send('Runtime.enable')]).catch(() => {});
      await begin();
    };
    await Promise.all(context.pages().map(start));
    context.on('page', start);
    await use();
    await Promise.all([...sessions.values()].map(take));
    if (!result.length) return;
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, `e2e-${randomUUID()}.json`), JSON.stringify({ result }));
  }, { auto: true }],

  app: async ({ page }, use) => {
    await use(new App(page));
  },
});

export { expect };

export class App {
  constructor(page) { this.page = page; }

  url(path = '') { return `${API()}/app/${path}`; }

  async open(path = '') {
    await this.page.goto(this.url(path));
    await expect(this.page.locator('#view')).not.toBeEmpty();
    return this;
  }

  view(name) { return this.page.locator(`.nav [data-view="${name}"]`); }

  async go(name) {
    await this.page.locator(`[data-view="${name}"]`).first().click();
    await expect(this.page.locator(`[data-view="${name}"][aria-current="page"]`).first()).toBeVisible();
  }

  cards() { return this.page.locator('#view .card'); }

  card(title) { return this.page.locator('#view .card', { has: this.page.getByRole('link', { name: title, exact: true }) }); }

  badge(view) { return this.page.locator(`[data-count="${view}"]`); }

  /** Follow a feed through the Feeds view; resolves with the result line. */
  async follow(url) {
    await this.go('feeds');
    await this.page.locator('#addUrl').fill(url);
    await this.page.locator('#addForm button[type="submit"]').click();
    const result = this.page.locator('#addResult');
    await expect(result).not.toHaveText(/…|\.\.\./, { timeout: 15_000 });
    await expect(result.locator('.pill, .err')).toBeVisible({ timeout: 15_000 });
    return result;
  }

  /** Read a value from the app's IndexedDB kv store. */
  kv(key) {
    return this.page.evaluate((k) => new Promise((resolve, reject) => {
      const req = indexedDB.open('news');
      req.onerror = () => reject(req.error);
      req.onsuccess = () => {
        const get = req.result.transaction('kv').objectStore('kv').get(k);
        get.onsuccess = () => { resolve(get.result?.v ?? null); req.result.close(); };
        get.onerror = () => reject(get.error);
      };
    }), key);
  }

  /** Write a value into the app's IndexedDB kv store – the app reads it on its next start. */
  setKv(key, value) {
    return this.page.evaluate(([k, v]) => new Promise((resolve, reject) => {
      const req = indexedDB.open('news');
      req.onerror = () => reject(req.error);
      req.onsuccess = () => {
        const tx = req.result.transaction('kv', 'readwrite');
        tx.objectStore('kv').put({ k, v });
        tx.oncomplete = () => { resolve(); req.result.close(); };
        tx.onerror = () => reject(tx.error);
      };
    }), [key, value]);
  }

  /** Make every feed's last fetch look `ms` older and the last refresh long ago (next start refreshes). */
  async ageFetches(ms) {
    const st = await this.kv('fetchState');
    for (const s of Object.values(st)) s.at -= ms;
    await this.setKv('fetchState', st);
    await this.setKv('lastRefresh', 0);
  }

  /** Number of local changes not yet pushed to the sync server. */
  pending() {
    return this.page.evaluate(() => new Promise((resolve, reject) => {
      const req = indexedDB.open('news');
      req.onerror = () => reject(req.error);
      req.onsuccess = () => {
        const c = req.result.transaction('outbox').objectStore('outbox').count();
        c.onsuccess = () => { resolve(c.result); req.result.close(); };
        c.onerror = () => reject(c.error);
      };
    }));
  }

  toast() { return this.page.locator('#toast'); }
}
