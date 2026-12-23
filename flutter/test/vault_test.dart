// Gherkin: gherkin/mobile_app.feature
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/vault.dart';

// INFO: tests/fixtures/sync/vectors.json holds blobs sealed by the PWA (tools/sync-vectors.mjs) and by this app;
//       each side must open the other's – PWA and native app pair without a device in CI.
//       NR_WRITE_VECTORS=1 rewrites the Flutter half after the PWA half changed.
void main() {
  final file = File('../tests/fixtures/sync/vectors.json');
  final v = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  final device = DeviceKey(((v['device'] as Map)['pkcs8']) as String, ((v['device'] as Map)['pub']) as String);
  final deviceId = (v['device'] as Map)['id'] as String;

  setUpAll(() async {
    if (Platform.environment['NR_WRITE_VECTORS'] != '1') return;
    final keys = await deriveVaultKeys(v['vaultKey'] as String);
    v['flutter'] = {
      'snapshot': b64uEncode(await seal(keys.aes, v['snapshot'])),
      'forward': b64uEncode(await seal(keys.aes, {
        'v': 1, 'at': 1800000000004, 'envelopes': [await wrapKey(v['newKey'] as String, deviceId, device.pub)],
      }, forward: true)),
    };
    file.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(v)}\n');
  });

  for (final side in ['pwa', 'flutter']) {
    test('a snapshot sealed by the $side opens with the same records', () async {
      final keys = await deriveVaultKeys(v['vaultKey'] as String);
      expect(keys.token, v['token'], reason: 'the bearer token is derived like in the PWA');
      final (forward, data) = await open(keys.aes, b64uDecode((v[side] as Map)['snapshot'] as String));
      expect(forward, isFalse);
      expect(data, v['snapshot']);
    });

    test('a forward sealed by the $side hands this device the new key', () async {
      final keys = await deriveVaultKeys(v['vaultKey'] as String);
      final (forward, data) = await open(keys.aes, b64uDecode((v[side] as Map)['forward'] as String));
      expect(forward, isTrue);
      final env = ((data as Map)['envelopes'] as List).single;
      expect(await unwrapKey(env, device), v['newKey']);
      expect(await unwrapKey(env, await newDeviceKey()), isNull, reason: 'another device cannot open it');
      expect(await unwrapKey({...(env as Map), 'id': 'other'}, device), isNull, reason: 'the device id is bound in');
    });
  }

  test('a wrong key, a foreign format and a gzip bomb are refused with the PWA\'s codes', () async {
    final keys = await deriveVaultKeys(randomKey());
    final blob = b64uDecode((v['pwa'] as Map)['snapshot'] as String);
    expect(() => open(keys.aes, blob), throwsA(isA<VaultError>().having((e) => e.code, 'code', 'decrypt')));
    expect(() => open(keys.aes, Uint8List.fromList([...utf8.encode('XXXX'), ...blob.sublist(4)])), throwsA(isA<VaultError>().having((e) => e.code, 'code', 'format')));
    expect(() => open(keys.aes, blob.sublist(0, 20)), throwsA(isA<VaultError>().having((e) => e.code, 'code', 'format')));
    final bomb = gzip.encode(Uint8List(5000));
    expect(() => gunzip(bomb, max: 4096), throwsA(isA<VaultError>().having((e) => e.code, 'code', 'format')));
    expect(gunzip(bomb, max: 5000).length, 5000);
  });

  test('keys are 43 base64url characters', () {
    expect(isValidKey(randomKey()), isTrue);
    for (final bad in ['', 'x' * 42, '${'x' * 42}+', 42, null]) {
      expect(isValidKey(bad), isFalse, reason: '$bad');
    }
  });
}
