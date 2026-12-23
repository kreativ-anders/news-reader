import 'records.dart';

// INFO: the rules of app/js/sync.js and app/js/db.js that decide what goes into the sync data – pure functions,
//       identical on every device, run from the same executable features as the PWA (gherkin/executable/).

const day = 86400000;
const maxSkewMs = day;
const pruneAfterMs = 180 * day;
// INFO: dismissed / reset-to-new items
const pruneTriagedMs = 30 * day;
// INFO: = INITIAL_WINDOW_MS – unsorted posts of this age travel with the sync data, the newest carryMax of them
const carryMs = 14 * day;
const carryMax = 1000;
const defaultMaxBytes = 1000000;
const nearlyFull = 0.75;
const deviceIdleMs = 365 * day;
const itemStates = ['new', 'reading', 'later', 'done', 'dismissed'];

bool _str(Object? v) => v is String;
bool _optStr(Object? v) => v == null || v is String;
bool _num(Object? v) => v is num && v.isFinite && v.abs() < 8.64e15;
bool _optNum(Object? v) => v == null || _num(v);
bool _optFlag(Object? v) => v == null || v == 0 || v == 1 || v == false || v == true;

final _schema = <String, bool Function(Map<Object?, Object?>)>{
  'feed': (d) => _str(d['url']) && _optStr(d['title']) && _optStr(d['g']) && _optNum(d['since']) && _optNum(d['added']) && _optFlag(d['d']),
  'item': (d) =>
      itemStates.contains(d['s']) && _optStr(d['t']) && _optStr(d['u']) && _optStr(d['i']) && _optStr(d['f']) &&
      (_optStr(d['p']) || _num(d['p'])) && _optFlag(d['c']),
  'device': (d) =>
      _optStr(d['name']) && _optStr(d['platform']) && _optStr(d['pub']) && _optNum(d['since']) && _optNum(d['seen']) && _optFlag(d['r']),
};

/// = validRecord in db.js: shape check for records written by other devices; unknown extra fields are kept.
bool validRecord(Object? r, int now) {
  if (r is! Map) return false;
  final kind = r['kind'], id = r['id'], at = r['updatedAt'], data = r['data'];
  return kind is String && _schema.containsKey(kind) && id is String && id.isNotEmpty && id.length <= 200 &&
      _num(at) && (at as num) >= 0 && at <= now + maxSkewMs && data is Map && _schema[kind]!(data);
}

Rec recFromJson(Map<Object?, Object?> r) =>
    Rec(r['kind'] as String, r['id'] as String, Map<String, Object?>.from(r['data'] as Map), (r['updatedAt'] as num).toInt());

/// = prunable in sync.js – deterministic on every device, so pruned records cannot be brought back by an old one.
bool prunable(Rec r, int now) {
  final age = now - r.updatedAt;
  if (r.kind == 'item') {
    final s = r.data['s'];
    return s == 'dismissed' || s == 'new' ? age >= pruneTriagedMs : s == 'done' && age >= pruneAfterMs;
  }
  if (age < pruneAfterMs) return false;
  if (r.kind == 'feed') return r.gone;
  return r.kind == 'device';
}

/// = isCarried: an unsorted post in the sync data ("new" + c:1), never a local record.
bool isCarried(Rec r) => r.kind == 'item' && r.data['s'] == 'new' && r.data['c'] == 1;

/// = slim: dismissed items keep only what stats and search need, "new" only the state.
Rec slim(Rec r) {
  if (r.kind != 'item' || isCarried(r)) return r;
  final s = r.data['s'];
  if (s == 'new') return r.copy(data: {'s': s});
  if (s != 'dismissed') return r;
  return r.copy(data: {'s': s, for (final k in ['f', 't', 'u']) if (r.data[k] is String && (r.data[k] as String).isNotEmpty) k: r.data[k]});
}

/// = carried: entries of followed feeds without a decision, with a believable date inside carryMs – newest carryMax.
List<Rec> carried(Iterable<Entry> entries, Iterable<Rec> records, int now) {
  final decided = <String>{}, live = <String>{};
  for (final r in records) {
    if (r.kind == 'item') {
      decided.add(r.id);
    } else if (r.kind == 'feed' && !r.gone) {
      live.add(r.id);
    }
  }
  final out = <Rec>[];
  for (final e in entries) {
    final ts = DateTime.tryParse(e.publishedAt ?? '')?.millisecondsSinceEpoch;
    if (!live.contains(e.feedId) || decided.contains(e.id) || e.url.isEmpty || ts == null) continue;
    if (ts > now || ts > (e.firstSeen == 0 ? now : e.firstSeen) || now - ts >= carryMs) continue;
    out.add(Rec('item', e.id, {
      's': 'new', 'c': 1, 'f': e.feedId, 'u': e.url, 'p': e.publishedAt,
      if (e.title.isNotEmpty && e.title != e.url) 't': e.title,
      if (e.image.isNotEmpty) 'i': e.image,
    }, ts));
  }
  out.sort((a, b) => b.updatedAt - a.updatedAt);
  return out.length > carryMax ? out.sublist(0, carryMax) : out;
}

Map<String, Object?> snapshot(Iterable<Rec> records, int now) => {'v': 1, 'at': now, 'records': [for (final r in records) slim(r).toJson()]};

class SyncFill {
  SyncFill(this.bytes, this.max, this.percent, this.nearlyFull);

  final int bytes, max, percent;
  final bool nearlyFull;
}

/// = syncFill: how full the sync data is; null until this device read or wrote it once.
SyncFill? syncFill(int? bytes, int? max) {
  if (bytes == null || bytes < 0) return null;
  final m = max != null && max > 0 ? max : defaultMaxBytes;
  final ratio = bytes / m;
  return SyncFill(bytes, m, (ratio * 100).floor().clamp(0, 100), ratio >= nearlyFull);
}

/// = isIdleDevice: only a hint – a device without any timestamp is never flagged.
bool isIdleDevice(Rec d, String? own, int now) {
  int n(Object? v) => v is num && v.isFinite ? v.toInt() : 0;
  // INFO: seen || since, like the PWA – a seen of 0 falls back to since
  final at = n(d.data['seen']) != 0 ? n(d.data['seen']) : n(d.data['since']);
  return d.id != own && at > 0 && now - at >= deviceIdleMs;
}

/// = nextStamp: newer than the current version, even if that one carries a (skewed) future timestamp.
int nextStamp(Rec cur, int now) => cur.updatedAt <= now + maxSkewMs ? (now > cur.updatedAt + 1 ? now : cur.updatedAt + 1) : now;

const _tooLargeTarget = 800000;

/// = shrink: after a 413 the oldest finished items (done / dismissed / new) to drop, as many as the size estimate says.
Set<String> shrinkDrop(List<Rec> records, int size) {
  final finished = records.where((r) => r.kind == 'item' && ['done', 'dismissed', 'new'].contains(r.data['s'])).toList()
    ..sort((a, b) => a.updatedAt - b.updatedAt);
  final excess = (records.length * (1 - _tooLargeTarget / (size > _tooLargeTarget + 1 ? size : _tooLargeTarget + 1))).ceil();
  return {for (final r in finished.take(excess)) '${r.kind}:${r.id}'};
}
