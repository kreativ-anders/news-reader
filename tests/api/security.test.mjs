// Production configuration (strict profile): SSRF protection, rate limits, blocked paths.
// Gherkin: gherkin/server_protection.feature
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { describe, it } from 'node:test';
import { servers, assertError } from './helpers.mjs';

const s = servers('strict');

describe('SSRF (production config)', () => {
  it('private, loopback and metadata addresses are refused by both endpoints', async () => {
    for (const url of [s.fx.url + '/feeds/rss.xml', 'http://localhost/', 'http://169.254.169.254/latest/meta-data/', 'http://[::1]/', 'http://10.0.0.1/', 'http://0.0.0.0/']) {
      const r = await s.collect(url);
      assert.equal(r.status, 400, url);
      assert.match(r.json.error.code, /^(FORBIDDEN_HOST|DNS_FAILED)$/, url);
      const a = await s.get(`/api/article?url=${encodeURIComponent(url)}`);
      assert.equal(a.status, 400, url);
    }
  });

  it('only web ports are allowed (NR_ALLOWED_PORTS)', async () => {
    for (const url of ['http://example.org:22/', 'http://example.org:6379/', 'https://example.org:25/feed']) {
      assertError(await s.collect(url), 400, 'FORBIDDEN_HOST');
    }
  });

  it('unresolvable host → DNS_FAILED', async () => {
    assertError(await s.collect('https://does-not-exist.invalid/feed'), 400, 'DNS_FAILED');
  });
});

describe('rate limits (production config)', () => {
  it('Sync: at most 5 new vaults per IP and day', async () => {
    const statuses = [];
    for (let i = 0; i < 6; i++) {
      const body = Buffer.concat([Buffer.from('NRS1'), Buffer.from([0]), randomBytes(40)]);
      const r = await s.get('/api/sync', { method: 'PUT', body, headers: { Authorization: `Bearer ${randomBytes(32).toString('base64url')}`, 'If-None-Match': '*' } });
      statuses.push(r.status);
    }
    assert.deepEqual(statuses, [201, 201, 201, 201, 201, 429]);
  });

  it('only a salted hash of the IP is stored', async () => {
    const { readdirSync, readFileSync } = await import('node:fs');
    const dir = `${s.api.dir}/var/rate`;
    for (const f of readdirSync(dir)) {
      if (f === '.salt' || f === '.gc') continue; // INFO: .gc holds the time of the last cleanup (src/gc.php)
      assert.match(f, /^[0-9a-f]{64}$/);
      assert.ok(!readFileSync(`${dir}/${f}`, 'utf8').includes('127.0.0.1'));
    }
  });
});

describe('never served', () => {
  for (const path of ['/src/config.php', '/src/sync.php', '/var/rate/.salt', '/tools/build-i18n.php', '/gherkin/sync.feature', '/wiki/Home.md', '/flutter/pubspec.yaml', '/.gitignore', '/.git/config']) {
    it(path, async () => {
      const r = await s.get(path);
      assert.equal(r.status, 404);
      assert.ok(!r.text.includes('<?php'));
    });
  }

  it('the 404 answer is the site page in the visitor\'s language; the API keeps its JSON errors', async () => {
    const lang = async (path, al) => (await s.get(path, al ? { headers: { 'Accept-Language': al } } : {})).text.match(/<html lang="([a-z]+)"/)?.[1];
    assert.equal(await lang('/gherkin/sync.feature'), 'en');
    assert.equal(await lang('/gherkin', 'de-DE,de;q=0.9'), 'de');
    assert.equal(await lang('/fr/no-such-page', 'de'), 'fr');
    assert.equal(await lang('/no-such-page', 'en-US,es;q=0.8'), 'en');
    const api = await s.get('/api/no-such-endpoint');
    assert.equal(api.status, 404);
    assert.equal(api.json?.error?.code, 'NOT_FOUND');
  });
});

describe('storage reset', () => {
  const reset = (method, site) => s.get('/api/reset', { method, redirect: 'manual', headers: site ? { 'Sec-Fetch-Site': site } : {} });

  it('the app\'s own request makes the browser clear the storage of News and leads back to the app', async () => {
    for (const method of ['GET', 'POST']) {
      const r = await reset(method, 'same-origin');
      assert.equal(r.status, 303, method);
      assert.equal(r.header('location'), '../app/');
      assert.equal(r.header('clear-site-data'), '"cache", "storage"');
      assert.match(r.header('cache-control') || '', /no-store/);
    }
  });

  it('another site, a typed address or an embedded image cannot wipe the data of News', async () => {
    for (const site of ['cross-site', 'same-site', 'none', '']) {
      const r = await reset('GET', site);
      assert.equal(r.status, 303, site);
      assert.equal(r.header('clear-site-data'), null, `Sec-Fetch-Site: ${site || '(missing)'}`);
    }
    assertError(await reset('PUT', 'same-origin'), 405, 'METHOD_NOT_ALLOWED');
  });
});
