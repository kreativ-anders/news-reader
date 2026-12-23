// Writes the PWA half of tests/fixtures/sync/vectors.json with the real functions of app/js/sync.js: a sync key,
// a device key pair, a sealed snapshot and a forward. The Flutter half comes from
// `cd flutter && NR_WRITE_VECTORS=1 flutter test test/vault_test.dart`. Both test suites open the other side's blobs.
// Usage: node tools/sync-vectors.mjs   (only when the format changes – the vectors are pinned on purpose)
import { readFileSync, writeFileSync, existsSync } from 'node:fs';

globalThis.window ??= globalThis;
const { deriveVaultKeys, encrypt, wrapKey } = await import('../app/js/sync.js');

const FILE = new URL('../tests/fixtures/sync/vectors.json', import.meta.url);
const b64u = (b) => Buffer.from(b).toString('base64url');
const key = () => b64u(crypto.getRandomValues(new Uint8Array(32)));
const enc = new TextEncoder();

const RECORDS = [
  { kind: 'feed', id: 'f1lyx2l3zp6b', updatedAt: 1800000000000, data: { url: 'https://blog.example.org/ümlaut/feed?x=1&y=ä', title: 'Blög – €', g: 'News' } },
  { kind: 'item', id: 'e1', updatedAt: 1800000000001, data: { s: 'later', t: 'Ein Titel mit „Zeichen“ 🎉', u: 'https://example.org/1', f: 'f1lyx2l3zp6b', p: '2026-12-01T10:00:00Z' } },
  { kind: 'device', id: 'd1', updatedAt: 1800000000002, data: { name: 'Phone', platform: 'iPhone', since: 1, seen: 2, pub: 'x' } },
];

const vaultKey = key();
const keys = await deriveVaultKeys(vaultKey);
const pair = await crypto.subtle.generateKey({ name: 'ECDH', namedCurve: 'P-256' }, true, ['deriveBits']);
const device = {
  id: 'dev-vectors',
  pkcs8: b64u(await crypto.subtle.exportKey('pkcs8', pair.privateKey)),
  pub: b64u(await crypto.subtle.exportKey('raw', pair.publicKey)),
};
const newKey = key();
const snapshot = { v: 1, at: 1800000000003, records: RECORDS };
const forward = { v: 1, at: 1800000000004, envelopes: [await wrapKey(newKey, device.id, device.pub)] };

const old = existsSync(FILE) ? JSON.parse(readFileSync(FILE, 'utf8')) : {};
writeFileSync(FILE, JSON.stringify({
  info: 'Pinned sync vectors – tools/sync-vectors.mjs (pwa) and flutter/test/vault_test.dart (flutter). Test data only.',
  vaultKey, token: keys.token, device, snapshot, newKey,
  pwa: {
    snapshot: b64u(await encrypt(keys.aes, snapshot, [0x4e, 0x52, 0x53, 0x31], enc.encode('newsreader-sync-v1'))),
    forward: b64u(await encrypt(keys.aes, forward, [0x4e, 0x52, 0x46, 0x31], enc.encode('newsreader-sync-v1 forward'))),
  },
  flutter: old.vaultKey === vaultKey ? old.flutter : null,
}, null, 2) + '\n');
console.log('wrote', FILE.pathname);
