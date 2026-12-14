// "Reset this device" on the storage error screen: every step may fail or hang, the reset still reaches the server.
// Gherkin: gherkin/offline.feature
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { resetStorage } from '../../app/js/reset.js';

const APP = 'https://news.example/app/';
const UNKNOWN = () => new DOMException('Internal error.', 'UnknownError');

function browser({ idb = 'ok', caches = 'ok', sw = 'ok' } = {}) {
  const log = [];
  const settle = (q) => setTimeout(() => q.onsuccess?.());
  const env = {
    dbName: 'news',
    indexedDB: {
      deleteDatabase(name) {
        log.push(`delete db ${name}`);
        if (idb === 'throw') throw UNKNOWN();
        const q = {};
        if (idb === 'ok') settle(q);
        if (idb === 'blocked') setTimeout(() => q.onblocked?.());
        return q; // INFO: 'hang' never settles
      },
    },
    caches: {
      keys: async () => {
        if (caches === 'reject') throw UNKNOWN();
        if (caches === 'hang') return new Promise(() => {});
        return ['news-0.8.30', 'news-0.8.31'];
      },
      delete: async (k) => { log.push(`delete cache ${k}`); return true; },
    },
    serviceWorker: {
      getRegistrations: async () => {
        if (sw === 'reject') throw UNKNOWN();
        return [{ unregister: async () => { log.push('unregister'); return true; } }];
      },
    },
    location: { href: APP + '#settings', replace: (url) => log.push(`go ${url}`) },
  };
  return { env, log };
}

test('reset: deletes the database, the caches and the worker, then lets the server clear the rest', async () => {
  const { env, log } = browser();
  await resetStorage(env, 50);
  assert.deepEqual(log, ['delete db news', 'delete cache news-0.8.30', 'delete cache news-0.8.31', 'unregister', 'go https://news.example/api/reset']);
});

test('reset: a damaged profile where every step throws or rejects still reaches the server', async () => {
  const { env, log } = browser({ idb: 'throw', caches: 'reject', sw: 'reject' });
  await resetStorage(env, 50);
  assert.equal(log.at(-1), 'go https://news.example/api/reset');
});

test('reset: a step that never settles does not keep the user stuck', async () => {
  const { env, log } = browser({ idb: 'hang', caches: 'hang' });
  const started = Date.now();
  await resetStorage(env, 30);
  assert.equal(log.at(-1), 'go https://news.example/api/reset');
  assert.ok(Date.now() - started < 1000);
});

test('reset: a blocked database delete counts as done, and missing browser APIs are skipped', async () => {
  const { env, log } = browser({ idb: 'blocked' });
  await resetStorage({ ...env, caches: undefined, serviceWorker: undefined }, 50);
  assert.deepEqual(log, ['delete db news', 'go https://news.example/api/reset']);
});
