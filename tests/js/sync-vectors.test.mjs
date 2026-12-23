// Gherkin: gherkin/mobile_app.feature
// Source: app/js/sync.js (deriveVaultKeys, encrypt, decrypt, wrapKey, unwrapKey)
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

// INFO: encrypt() asks window for CompressionStream – Node has it globally
globalThis.window ??= globalThis;
const { deriveVaultKeys, decrypt, unwrapKey } = await import('../../app/js/sync.js');

// INFO: blobs sealed by the PWA (tools/sync-vectors.mjs) and by the native app (flutter/test/vault_test.dart) –
//       each side opens the other's, so a phone with the app pairs with a browser without a device in CI
const v = JSON.parse(readFileSync(new URL('../fixtures/sync/vectors.json', import.meta.url), 'utf8'));
const bytes = (s) => new Uint8Array(Buffer.from(s, 'base64url'));
const privateKey = () => crypto.subtle.importKey('pkcs8', bytes(v.device.pkcs8), { name: 'ECDH', namedCurve: 'P-256' }, false, ['deriveBits']);

for (const side of ['pwa', 'flutter']) {
  test(`a snapshot sealed by the ${side} opens with the same records`, async () => {
    const keys = await deriveVaultKeys(v.vaultKey);
    assert.equal(keys.token, v.token);
    const blob = await decrypt(keys.aes, bytes(v[side].snapshot));
    assert.equal(blob.forward, false);
    assert.deepEqual(blob.data, v.snapshot);
  });

  test(`a forward sealed by the ${side} hands the device the new key`, async () => {
    const keys = await deriveVaultKeys(v.vaultKey);
    const blob = await decrypt(keys.aes, bytes(v[side].forward));
    assert.equal(blob.forward, true);
    const [env] = blob.data.envelopes;
    assert.equal(env.id, v.device.id);
    assert.equal(await unwrapKey(env, await privateKey()), v.newKey);
    assert.equal(await unwrapKey({ ...env, id: 'other' }, await privateKey()), null);
  });
}
