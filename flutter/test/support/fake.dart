import 'dart:io';

import 'package:news_reader/core/collector.dart';
import 'package:news_reader/core/reader.dart';
import 'package:news_reader/core/store.dart';

const now = 1767225600000; // 2026-01-01T00:00:00Z
String iso(int ms) => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).toIso8601String();

/// Answers /api/collect from a map: url → response or CollectorError.
class FakeCollector extends Collector {
  FakeCollector(this.answers);

  final Map<String, Object> answers;
  final calls = <String>[];

  @override
  Future<Map<String, Object?>> collect(String server, String url, {bool refresh = false}) async {
    calls.add(url);
    final a = answers[url];
    if (a is CollectorError) throw a;
    if (a == null) throw CollectorError('NO_FEED_DETECTED');
    return a as Map<String, Object?>;
  }
}

Map<String, Object?> feedResponse(String title, int count, {int every = 86400000, String prefix = 'e'}) => {
      'source': {'title': title},
      'entries': [
        for (var n = 0; n < count; n++)
          {'id': '$prefix$n', 'url': 'https://example.com/$prefix$n', 'title': 'Post $n', 'publishedAt': iso(now - n * every)},
      ],
    };

/// Keeps the snapshot in memory – for widget tests, whose fake clock does not run real file I/O.
class MemoryStore extends Store {
  MemoryStore() : super(Directory.systemTemp);

  Snapshot last = Snapshot();

  @override
  Future<Snapshot> load() async => last;

  @override
  Future<void> save(Snapshot s) async => last = s;
}

Reader memoryReader(FakeCollector c) => Reader(MemoryStore(), c, clock: () => now);

Future<(Reader, Directory)> makeReader(FakeCollector c, {int Function()? clock}) async {
  final dir = await Directory.systemTemp.createTemp('news-test-');
  final r = Reader(Store(dir), c, clock: clock ?? () => now);
  await r.load();
  return (r, dir);
}
