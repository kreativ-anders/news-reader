import 'collector.dart';
import 'feed_id.dart';
import 'opml.dart';
import 'records.dart';
import 'store.dart';

// INFO: the app state without any Flutter – the rules of app/js/app.js: posts arrive newest first and move only by
//       the user's decision (new → later / dismissed / done). Lists are derived from the records on every read.

// INFO: a new subscription shows the last 14 days, but at least the newest 3 entries
const initialWindowMs = 14 * 86400000;
const initialMinEntries = 3;
// INFO: dismissed/new records are pruned after 30 days by sync – older entries must not come back as new
const keepUnseenMs = 30 * 86400000;
const _refreshParallel = 3;
const _importParallel = 4;
// INFO: an imported feed is added even if the server is busy or unreachable – the next refresh fills it
const _retryLater = {'RATE_LIMITED', 'BUSY', 'TIMEOUT', 'UNREACHABLE'};

class ReaderError implements Exception {
  ReaderError(this.key);

  /// i18n key of the app's texts, e.g. err.invalid_url
  final String key;
}

class FollowResult {
  FollowResult(this.title, this.count);

  final String title;
  final int count;
}

class ImportResult {
  ImportResult(this.found, this.todo, this.failed);

  /// feeds in the file, feeds that were not followed yet
  final int found, todo;
  /// address → error of the feeds that could not be added
  final Map<String, Object> failed;
}

class Reader {
  Reader(this._store, this._collector, {int Function()? clock}) : _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch);

  final Store _store;
  final Collector _collector;
  final int Function() _now;
  final _listeners = <void Function()>[];

  final Map<String, Rec> feeds = {};
  final Map<String, Rec> items = {};
  final Map<String, Entry> entries = {};
  final Set<String> _outbox = {};
  final Map<String, Object?> kv = {};
  /// feed id → last error code of a refresh, per device and not stored
  final Map<String, CollectorError> failed = {};

  void listen(void Function() fn) => _listeners.add(fn);
  void _changed() {
    for (final fn in List.of(_listeners)) {
      fn();
    }
  }

  Future<void> load() async {
    final s = await _store.load();
    for (final r in s.records) {
      (r.kind == 'feed' ? feeds : items)[r.id] = r;
    }
    for (final e in s.entries) {
      entries[e.id] = e;
    }
    _outbox.addAll(s.outbox);
    kv.addAll(s.kv);
    _changed();
  }

  Future<void> _save() => _store.save(Snapshot(
        records: [...feeds.values, ...items.values],
        entries: entries.values.toList(),
        outbox: Set.of(_outbox),
        kv: Map.of(kv),
      ));

  Future<void> _commit(List<Rec> records) async {
    for (final r in records) {
      (r.kind == 'feed' ? feeds : items)[r.id] = r;
      _outbox.add('${r.kind}:${r.id}');
    }
    // INFO: lists change before the write finishes – a swiped card must be gone in the very next frame
    _changed();
    await _save();
  }

  Future<void> setKv(String key, Object? value) async {
    kv[key] = value;
    await _save();
    _changed();
  }

  String get server => (kv['server'] as String?)?.isNotEmpty == true ? kv['server'] as String : defaultServer;

  Future<void> setServer(String value) async {
    final url = value.trim().isEmpty ? '' : httpUrl(normalizeUrl(value));
    if (value.trim().isNotEmpty && url.isEmpty) throw ReaderError('err.invalid_url');
    kv['server'] = url;
    await _save();
    _changed();
  }

  // ── Feeds ──────────────────────────────────────────────────────────────

  List<Rec> get liveFeeds => feeds.values.where((f) => !f.gone).toList()
    ..sort((a, b) => feedTitle(a.id).toLowerCase().compareTo(feedTitle(b.id).toLowerCase()));

  String feedTitle(String id) {
    final f = feeds[id];
    if (f == null) return '';
    final t = f.str('title');
    return t.isNotEmpty ? t : hostOf(f.str('url'));
  }

  int _sinceOf(Rec f, int now) {
    final since = f.num_('since'), added = f.num_('added');
    return added < now - keepUnseenMs ? (since > now - keepUnseenMs ? since : now - keepUnseenMs) : since;
  }

  Future<FollowResult> follow(String input, {String title = '', String folder = '', bool later = false}) async {
    final url = normalizeUrl(input);
    if (url.isEmpty) throw ReaderError('err.invalid_url');
    final id = feedId(url);
    if (feeds[id] != null && !feeds[id]!.gone) throw ReaderError('err.already_following');
    Map<String, Object?> res;
    CollectorError? pending;
    try {
      res = await _collector.collect(server, url);
    } on CollectorError catch (e) {
      if (!later || !_retryLater.contains(e.code)) rethrow;
      res = const {};
      pending = e;
    }
    final source = res['source'] is Map ? Map<String, Object?>.from(res['source'] as Map) : const <String, Object?>{};
    // INFO: two addresses of the same site (page and feed) resolve to one feed
    final resolved = httpUrl(source['feedUrl']);
    if (resolved.isNotEmpty && resolved != url && liveFeeds.any((f) => f.id == feedId(resolved))) {
      throw ReaderError('err.already_following');
    }
    final now = _now();
    final fresh = _toEntries(res['entries'], id, (_) => now);
    final times = fresh.map((e) => e.time).toList()..sort((a, b) => b - a);
    final nth = times.isEmpty ? null : times[(times.length < initialMinEntries ? times.length : initialMinEntries) - 1];
    final since = nth == null || now - initialWindowMs < nth ? now - initialWindowMs : nth;
    final name = cleanTitle(title.isNotEmpty ? title : source['title'] as String?);
    final rec = Rec('feed', id, {'url': url, 'title': name.isNotEmpty ? name : hostOf(url), 'since': since, 'added': now}, now);
    final g = folder.trim();
    if (g.isNotEmpty) rec.data['g'] = g.length > 60 ? g.substring(0, 60) : g;
    for (final e in fresh) {
      entries[e.id] = e;
    }
    if (pending != null) {
      failed[id] = pending;
    } else {
      failed.remove(id);
    }
    await _commit([rec]);
    return FollowResult(rec.str('title'), fresh.length);
  }

  /// Follows the feeds of an OPML file that are not followed yet, four at a time, like the PWA.
  Future<ImportResult> importOpml(List<OpmlFeed> list, {void Function(int done, int total)? progress}) async {
    final seen = <String>{};
    final todo = [
      for (final f in list)
        if (normalizeUrl(f.url) case final u when u.isNotEmpty && !(feeds[feedId(u)]?.gone == false) && seen.add(feedId(u))) f,
    ];
    final failed = <String, Object>{};
    final queue = todo.toList();
    var done = 0;
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final f = queue.removeAt(0);
        try {
          await follow(f.url, title: f.title, folder: f.folder, later: true);
        } catch (e) {
          failed[f.url] = e;
        }
        progress?.call(++done, todo.length);
      }
    }

    await Future.wait([for (var i = 0; i < _importParallel; i++) worker()]);
    return ImportResult(list.length, todo.length, failed);
  }

  Future<void> unfollow(String id) async {
    final f = feeds[id];
    if (f == null) return;
    entries.removeWhere((_, e) => e.feedId == id);
    await _commit([f.copy(data: {'url': f.str('url'), 'title': f.str('title'), 'd': 1}, updatedAt: _now())]);
  }

  /// Checks every followed feed; returns the feeds that failed.
  Future<int> refresh({bool force = false}) async {
    final queue = liveFeeds.toList();
    final now = _now();
    var errors = 0;
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final f = queue.removeAt(0);
        try {
          final res = await _collector.collect(server, f.str('url'), refresh: force);
          final known = {for (final e in entries.values) if (e.feedId == f.id) e.id: e.firstSeen};
          final fresh = _toEntries(res['entries'], f.id, (id) => known[id] ?? now);
          final keep = {for (final e in fresh) e.id};
          entries.removeWhere((id, e) => e.feedId == f.id && !keep.contains(id) && e.firstSeen < now - keepUnseenMs);
          for (final e in fresh) {
            entries[e.id] = e;
          }
          failed.remove(f.id);
        } on CollectorError catch (e) {
          failed[f.id] = e;
          errors++;
        }
      }
    }

    await Future.wait([for (var i = 0; i < _refreshParallel; i++) worker()]);
    kv['lastRefresh'] = now;
    await _save();
    _changed();
    return errors;
  }

  List<Entry> _toEntries(Object? list, String feedId, int Function(String id) firstSeenOf) => [
        for (final raw in (list is List ? list : const []))
          if (raw is Map && raw['id'] is String && httpUrl(raw['url']).isNotEmpty)
            Entry(
              id: raw['id'] as String,
              feedId: feedId,
              url: httpUrl(raw['url']),
              title: (raw['title'] as String?)?.trim().isNotEmpty == true ? raw['title'] as String : httpUrl(raw['url']),
              summary: (raw['summary'] as String?) ?? '',
              image: httpUrl(raw['image']),
              author: raw['author'] is String ? (raw['author'] as String).substring(0, (raw['author'] as String).length.clamp(0, 80)) : '',
              publishedAt: (raw['publishedAt'] ?? raw['updatedAt']) as String?,
              firstSeen: firstSeenOf(raw['id'] as String),
            ),
      ];

  // ── Posts ──────────────────────────────────────────────────────────────

  String stateOf(String id) => items[id]?.s ?? 'new';

  List<Post> inbox() {
    final now = _now();
    final since = {for (final f in liveFeeds) f.id: _sinceOf(f, now)};
    final list = entries.values.where((e) => since.containsKey(e.feedId) && stateOf(e.id) == 'new' && e.time >= since[e.feedId]!).toList()
      ..sort((a, b) => b.time - a.time);
    return [for (final e in list) _post(e.id)];
  }

  /// later (incl. "reading"), done or dismissed – most recently moved first
  List<Post> itemsIn(String view) {
    final list = items.values.where((r) => (r.s == 'reading' ? 'later' : r.s) == view && r.data['h'] == null).toList()
      ..sort((a, b) => b.updatedAt - a.updatedAt);
    return [for (final r in list) _post(r.id)];
  }

  Post _post(String id) {
    final e = entries[id], r = items[id]?.data ?? const {};
    final url = e?.url ?? (r['u'] as String?) ?? '';
    return Post(
      id: id,
      url: url,
      title: e?.title ?? (r['t'] as String?) ?? url,
      feedId: e?.feedId ?? (r['f'] as String?) ?? '',
      time: e?.time ?? DateTime.tryParse((r['p'] as String?) ?? '')?.millisecondsSinceEpoch ?? 0,
      summary: e?.summary ?? '',
      image: e?.image.isNotEmpty == true ? e!.image : (r['i'] as String?) ?? '',
    );
  }

  // INFO: snapshot so "Later" and "Done" stay complete after the entry left the feed
  Rec _itemRecord(String id, String s, int now) {
    final e = entries[id];
    final prev = items[id]?.data ?? const {};
    final data = <String, Object?>{'s': s};
    void put(String k, Object? v) {
      if (v != null && v != '') data[k] = v;
    }

    put('t', e?.title ?? prev['t']);
    put('u', e?.url ?? prev['u']);
    put('f', e?.feedId ?? prev['f']);
    put('p', e?.publishedAt ?? prev['p']);
    put('i', (e?.image.isNotEmpty == true ? e!.image : null) ?? prev['i']);
    return Rec('item', id, data, now);
  }

  /// Moves posts and returns what they were before, for undo.
  Future<List<Rec?>> setState(List<String> ids, String s) async {
    final before = [for (final id in ids) items[id]];
    final now = _now();
    await _commit([for (final id in ids) _itemRecord(id, s, now)]);
    return before;
  }

  Future<void> restore(List<String> ids, List<Rec?> before) async {
    final now = _now();
    await _commit([
      for (var i = 0; i < ids.length; i++) before[i]?.copy(updatedAt: now) ?? _itemRecord(ids[i], 'new', now),
    ]);
  }
}
