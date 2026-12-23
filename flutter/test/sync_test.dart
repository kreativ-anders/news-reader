// Gherkin: gherkin/mobile_app.feature
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/feed_id.dart';
import 'package:news_reader/core/reader.dart';
import 'package:news_reader/core/sync.dart';
import 'package:news_reader/core/vault.dart';

import 'support/fake.dart';
import 'support/sync_server.dart';

const url = 'https://example.com/feed';

void main() {
  late SyncServer server;
  var clock = now;
  final collector = FakeCollector({url: feedResponse('Example', 3), 'https://other.example/feed': feedResponse('Other', 1, prefix: 'o')});

  Future<(Reader, Sync)> device(String name) async {
    final (r, _) = await makeReader(collector, clock: () => clock);
    return (r, Sync(r, transport: server.call, clock: () => clock, platform: name));
  }

  setUp(() {
    server = SyncServer();
    clock = now;
  });

  test('two paired devices share feeds and decisions, both ways', () async {
    final (a, sa) = await device('Phone');
    final (b, sb) = await device('Tablet');
    await a.follow(url, folder: 'Tech');
    await a.setState(['e0'], 'later');
    final key = randomKey();
    await sa.join(key);
    expect(sa.status.state, 'ok');
    expect(a.pending, 0, reason: 'everything reached the sync data');

    await sb.join(key);
    expect(b.feeds[feedId(url)]?.data['g'], 'Tech');
    expect(b.itemsIn('later').single.title, 'Post 0');
    // INFO: unsorted posts travel along, so B shows them although it never asked the source
    expect(b.inbox().map((p) => p.id), ['e1', 'e2']);

    clock += 1000;
    await b.setState(['e1'], 'dismissed');
    await sb.run();
    await sa.run();
    expect(a.stateOf('e1'), 'dismissed');
    expect(a.devices.values.map((d) => d.data['name']), unorderedEquals(['Phone', 'Tablet']));
  });

  test('a round with nothing new only asks – no upload', () async {
    final (a, sa) = await device('Phone');
    await a.follow(url);
    await sa.join(randomKey());
    server.log.clear();
    await sa.run();
    expect(server.log, ['GET']);
  });

  test('a change of another device in between is merged, not overwritten (412 → start over)', () async {
    final (a, sa) = await device('Phone');
    final (b, sb) = await device('Tablet');
    await a.follow(url);
    final key = randomKey();
    await sa.join(key);
    await sb.join(key);
    clock += 1000;
    await a.setState(['e0'], 'later');
    await b.setState(['e1'], 'done');
    await sb.run();
    await sa.run(); // INFO: A's etag is stale – its PUT gets 412, it fetches B's change and tries again
    await sb.run();
    for (final r in [a, b]) {
      expect([r.stateOf('e0'), r.stateOf('e1')], ['later', 'done']);
    }
  });

  test('the app opens sync data the PWA sealed and keeps its records', () async {
    final v = jsonDecode(File('../tests/fixtures/sync/vectors.json').readAsStringSync()) as Map<String, Object?>;
    final keys = await deriveVaultKeys(v['vaultKey'] as String);
    server.blobs[keys.token] = b64uDecode((v['pwa'] as Map)['snapshot'] as String);
    clock = 1800000000005;
    final (a, sa) = await device('Phone');
    await sa.join(v['vaultKey'] as String);
    expect(sa.status.state, 'ok');
    expect(a.feeds['f1lyx2l3zp6b']?.data['g'], 'News');
    expect(a.items['e1']?.data['s'], 'later');
    expect(a.devices.keys, containsAll(['d1', a.kv['deviceId']]));
    // INFO: and what the app wrote back still opens with the PWA's format – the same records plus this device
    final (_, data) = await open(keys.aes, server.blobs[keys.token]!);
    expect(((data as Map)['records'] as List).map((r) => (r as Map)['id']), containsAll(['f1lyx2l3zp6b', 'e1', 'd1']));
  });

  test('after a device was removed elsewhere, the app follows the forward to the new key', () async {
    final (a, sa) = await device('Phone');
    await a.follow(url);
    final key = randomKey();
    await sa.join(key);
    final next = randomKey(), old = await deriveVaultKeys(key);
    final env = await wrapKey(next, a.kv['deviceId'] as String, DeviceKey.fromJson(a.kv['deviceKey'])!.pub);
    server.blobs[old.token] = await seal(old.aes, {'v': 1, 'at': clock, 'envelopes': [env]}, forward: true);
    await sa.run();
    expect(a.kv['vaultKey'], next);
    expect(server.blobs[(await deriveVaultKeys(next)).token], isNotNull, reason: 'its data went to the new location');
    expect(sa.status.state, 'ok');
  });

  test('a forward without a key for this device means it was removed: it goes back to local only', () async {
    final (a, sa) = await device('Phone');
    await a.follow(url);
    final key = randomKey();
    await sa.join(key);
    final old = await deriveVaultKeys(key);
    server.blobs[old.token] = await seal(old.aes, {'v': 1, 'at': clock, 'envelopes': []}, forward: true);
    await sa.run();
    expect([sa.paired, sa.removed, sa.status.state], [false, true, 'local']);
    expect(a.liveFeeds, isNotEmpty, reason: 'the feeds stay on the device');
  });

  test('leaving takes this device off the list of the others', () async {
    final (a, sa) = await device('Phone');
    final (b, sb) = await device('Tablet');
    final key = randomKey();
    await sa.join(key);
    await sb.join(key);
    final id = a.kv['deviceId'];
    clock += 1000;
    await sa.leave();
    expect([sa.paired, sa.status.state, a.pending], [false, 'local', 0]);
    await sb.run();
    expect(b.devices[id]?.data['r'], 1);
  });

  test('sync data over the server limit drops the oldest finished posts and tries once more (413)', () async {
    final (a, sa) = await device('Phone');
    await a.follow(url);
    await a.setState(['e0', 'e1', 'e2'], 'done');
    final key = randomKey();
    await sa.join(key);
    final full = server.blobs.values.single.length;
    server.blobs.clear();
    a.kv.remove('etag');
    a.outboxAll();
    server.maxBytes = full - 1;
    await sa.run();
    expect(sa.status.state, 'ok');
    expect(a.items.length, lessThan(3));
  });

  test('an unreachable server is reported and nothing is lost', () async {
    final (a, sa) = await device('Phone');
    await a.follow(url);
    server.down = true;
    await sa.join(randomKey());
    expect(sa.status.state, 'unreachable');
    expect(a.pending, greaterThan(0));
    server.down = false;
    await sa.run();
    expect([sa.status.state, a.pending], ['ok', 0]);
    expect(sa.status.fill?.bytes, greaterThan(0));
  });

  test('a wrong key is refused, a damaged blob is an error and the app keeps working', () async {
    final (_, sa) = await device('Phone');
    expect(() => sa.join('nope'), throwsA(isA<SyncError>()));
    final key = randomKey();
    server.blobs[(await deriveVaultKeys(key)).token] = (await seal((await deriveVaultKeys(randomKey())).aes, {'v': 1}));
    await sa.join(key);
    expect([sa.status.state, sa.status.code], ['error', 'decrypt']);
  });

  test('without pairing, the daily housekeeping prunes and drops the outbox', () async {
    final (a, sa) = await device('Phone');
    await a.follow(url);
    await a.setState(['e0'], 'dismissed');
    clock += 31 * 86400000;
    await sa.init();
    expect([sa.status.state, a.pending, a.items.containsKey('e0')], ['local', 0, false]);
  });
}
