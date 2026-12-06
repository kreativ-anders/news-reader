import 'dart:convert';
import 'dart:io';

import 'records.dart';

// INFO: one JSON file per device instead of a database – the same stores as IndexedDB in the PWA
//       (records, outbox, entries, kv). Writes go to a temp file first and replace the old one, so a crash
//       mid-write keeps the previous state.

class Snapshot {
  Snapshot({List<Rec>? records, List<Entry>? entries, Set<String>? outbox, Map<String, Object?>? kv})
      : records = records ?? [],
        entries = entries ?? [],
        outbox = outbox ?? {},
        kv = kv ?? {};

  final List<Rec> records;
  final List<Entry> entries;
  // INFO: "kind:id" of records not yet synced – read by the sync round that comes with pairing
  final Set<String> outbox;
  final Map<String, Object?> kv;
}

class Store {
  Store(Directory dir) : _file = File('${dir.path}/news.json');

  final File _file;
  Future<void> _queue = Future.value();

  Future<Snapshot> load() async {
    if (!await _file.exists()) return Snapshot();
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, Object?>;
      if (j['v'] != 1) return Snapshot();
      return Snapshot(
        records: [for (final r in (j['records'] as List? ?? const [])) Rec.fromJson(Map<String, Object?>.from(r as Map))],
        entries: [for (final e in (j['entries'] as List? ?? const [])) Entry.fromJson(Map<String, Object?>.from(e as Map))],
        outbox: {for (final k in (j['outbox'] as List? ?? const [])) k as String},
        kv: Map<String, Object?>.from(j['kv'] as Map? ?? const {}),
      );
    } on FormatException {
      // WARNING: a damaged file is kept aside instead of being overwritten by an empty state
      await _file.rename('${_file.path}.broken-${DateTime.now().millisecondsSinceEpoch}');
      return Snapshot();
    }
  }

  /// Saves in call order; a later save never overtakes an earlier one.
  Future<void> save(Snapshot s) => _queue = _queue.then((_) => _write(s));

  Future<void> _write(Snapshot s) async {
    final body = jsonEncode({
      'v': 1,
      'records': [for (final r in s.records) r.toJson()],
      'entries': [for (final e in s.entries) e.toJson()],
      'outbox': s.outbox.toList(),
      'kv': s.kv,
    });
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(body, flush: true);
    await tmp.rename(_file.path);
  }
}
