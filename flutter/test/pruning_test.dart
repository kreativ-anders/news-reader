// Gherkin: gherkin/executable/pruning.feature
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/records.dart';
import 'package:news_reader/core/sync_rules.dart';

import 'support/gherkin.dart';

const now = 1800000000000;
String iso(int ts) => DateTime.fromMillisecondsSinceEpoch(ts, isUtc: true).toIso8601String();

Entry post(String feedId, int ts, {int n = 1, String? publishedAt, int firstSeen = now}) => Entry(
    id: 'e$n', feedId: feedId, url: 'https://x', title: 'Title', image: 'https://img', publishedAt: publishedAt ?? iso(ts), firstSeen: firstSeen);
Rec followed(String feedId) => Rec('feed', feedId, {'url': 'u'}, now);

// INFO: the heavy reader of tests/js/pruning.bdd.test.mjs – the same generator in double maths, so the same numbers
List<Rec> heavyReader(int decisions) {
  var seed = 1.0;
  double rnd() => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
  String rid(int n) => List.generate(n, (_) => (rnd() * 36).floor().toRadixString(36)).join();
  final words = 'climate council budget vote river school police match season report study market energy price housing election court health water train city region minister team record festival museum company workers strike storm'.split(' ');
  final feeds = List.generate(66, (i) => (id: rid(13), host: 'news$i.example.org'));
  Map<String, Object?> story(int i) {
    final f = feeds[i % feeds.length];
    final t = List.generate(6 + (rnd() * 8).floor(), (_) => words[(rnd() * words.length).floor()]).join(' ');
    return {'f': f.id, 't': t, 'u': 'https://${f.host}/2026/${t.replaceAll(' ', '-')}-${rid(6)}', 'i': 'https://cdn.${f.host}/img/${rid(24)}.jpg', 'p': iso(now - (rnd() * 14 * day).round())};
  }

  final records = [
    for (final f in feeds) Rec('feed', f.id, {'url': 'https://${f.host}/feed', 'title': f.host, 'since': now - 200 * day, 'added': now - 200 * day}, now - 90 * day),
  ];
  for (var n = 0; n < decisions; n++) {
    final x = rnd();
    final s = x < 0.6 ? 'dismissed' : x < 0.85 ? 'done' : x < 0.95 ? 'new' : 'later';
    final keep = {'dismissed': 29, 'new': 29, 'done': 179, 'later': 999}[s]!;
    records.add(Rec('item', rid(13), {'s': s, ...story(n)}, (now - rnd() * keep * day).round()));
  }
  final entries = List.generate(1000, (n) {
    final p = story(n);
    return Entry(id: rid(13), feedId: p['f'] as String, url: p['u'] as String, title: p['t'] as String, image: p['i'] as String, publishedAt: p['p'] as String, firstSeen: now);
  });
  return [...records.where((r) => !prunable(r, now)), ...carried(entries, records, now)];
}

void main() {
  final s = Steps();
  late Rec record, slimmed;
  var entries = <Entry>[];
  var records = <Rec>[];
  SyncFill? fill;
  List<Rec> travels() => carried(entries, records, now);
  final cases = <String, void Function()>{
    'already has a decision': () => records.add(Rec('item', 'e1', {'s': 'dismissed'}, now)),
    'belongs to a feed I do not follow': () => records[0] = Rec('feed', records[0].id, {'url': 'u', 'd': 1}, now),
    'was published 14 days ago': () => entries[0] = post('f1', now - 14 * day),
    'has no date': () => entries[0] = Entry(id: 'e1', feedId: 'f1', url: 'https://x', title: 'Title', image: 'https://img', firstSeen: now),
    'is dated in the future': () => entries[0] = post('f1', now + 3600000, firstSeen: now + 7200000),
    'is dated after this device saw it': () => entries[0] = post('f1', now - 3 * day, firstSeen: now - 4 * day),
  };
  final kinds = {
    'unfollowed feed': ('feed', {'url': 'u', 'd': 1}),
    'followed feed': ('feed', {'url': 'u'}),
    'device': ('device', <String, Object?>{}),
  };

  s.step('an item in state {string} last changed {int} days ago', (a) => record = Rec('item', 'i1', {'s': a[0]}, now - int.parse(a[1]) * day));
  s.re(r'^an? (unfollowed feed|followed feed|device) last changed (-?\d+) days ago$', (a) {
    final (kind, data) = kinds[a[0]]!;
    record = Rec(kind, 'r1', Map.of(data), now - int.parse(a[1]) * day);
  });
  s.re(r'^it is (kept|pruned)$', (a) => expect(prunable(record, now), a[0] == 'pruned'));

  s.step('an item in state {string} with feed, title, address, date and image', (a) {
    record = Rec('item', 'i1', {'s': a[0], 'f': 'f1', 't': 'Title', 'u': 'https://x', 'p': '2026-01-01', 'i': 'https://img'}, now);
  });
  s.step('it is slimmed for the sync data', (_) => slimmed = slim(record));
  s.re(r'^its data is (.+)$', (a) => expect(slimmed.data, jsonDecode(a[0])));
  s.step('the local item still has its image', (_) => expect(record.data['i'], 'https://img'));
  s.step('it is unchanged', (_) => expect(jsonEncode(slimmed.toJson()), jsonEncode(record.toJson())));

  s.step('an unsorted post of a followed feed {string} published {int} days ago', (a) {
    entries = [post(a[0], now - int.parse(a[1]) * day)];
    records = [followed(a[0])];
  });
  s.step('an unsorted post that travels with the sync data', (_) => record = carried([post('f1', now - day)], [followed('f1')], now).single);
  s.re(r'^the post (.+)$', (a) => cases[a[0]]!());
  s.step('it travels with the sync data', (_) => expect(travels().map((r) => r.id), ['e1']));
  s.step('it does not travel with the sync data', (_) => expect(travels(), isEmpty));
  s.re(r'^its sync data is (.+)$', (a) => expect(travels().first.data, jsonDecode(a[0].replaceAll('<published>', entries[0].publishedAt!))));
  s.step('its sync record is dated when the post was published, so any decision made after seeing it wins', (_) {
    expect(travels().first.updatedAt, DateTime.parse(entries[0].publishedAt!).millisecondsSinceEpoch);
  });
  s.step('{int} unsorted posts of a followed feed published within the last days', (a) {
    entries = List.generate(int.parse(a[0]), (i) => post('f1', now - (i + 1) * 60000, n: i));
    records = [followed('f1')];
  });
  s.step('the newest {int} travel with the sync data', (a) {
    expect(travels().map((r) => r.id), entries.take(int.parse(a[0])).map((e) => e.id));
  });

  s.re(r'^(\d+) decisions within the pruning periods: .+$', (a) => records = heavyReader(int.parse(a[0])));
  s.step('the sealed sync data stays below {int} bytes', (a) {
    // INFO: magic + flags + IV + GCM tag around the gzip of the snapshot
    final size = gzip.encode(utf8.encode(jsonEncode(snapshot(records, now)))).length + 4 + 1 + 12 + 16;
    expect(size, lessThan(int.parse(a[0])));
  });

  s.re(r'^the sync data has (\d+) bytes and the server allows (\d+|nothing \(old server\))$', (a) {
    fill = syncFill(int.parse(a[0]), a[1].startsWith('nothing') ? null : int.parse(a[1]));
  });
  s.step('this device has not read or written sync data yet', (_) => fill = syncFill(null, null));
  s.step('it is shown as {int} % full', (a) => expect(fill!.percent, int.parse(a[0])));
  s.re(r'^it (is shown|is not shown) as nearly full$', (a) => expect(fill!.nearlyFull, a[0] == 'is shown'));
  s.step('no fill level is shown', (_) => expect(fill, isNull));

  s.run('../gherkin/executable/pruning.feature');
}
