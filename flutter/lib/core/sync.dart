import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'reader.dart';
import 'records.dart';
import 'sync_rules.dart';
import 'vault.dart';

// INFO: the sync round of app/js/sync.js, unchanged: GET (If-None-Match) → open + merge (last write wins) → PUT the
//       full snapshot with If-Match / If-None-Match: * when this device knows more; 412 → start over. A forward
//       ("NRF1") after a device was removed is followed with this device's key. The server only sees the token and
//       sealed bytes. Not here yet: removing other devices (key rotation) – the PWA does that.

const _maxRounds = 5;
const _maintainEveryMs = day;
const _deviceTouchMs = 3600000;
const _timeout = Duration(seconds: 20);
const _maxBodyBytes = 34 << 20;

class SyncResponse {
  SyncResponse(this.status, this.headers, this.body);

  final int status;
  /// lower-case names
  final Map<String, String> headers;
  final Uint8List body;
  /// bytes this device sent with a PUT
  int size = 0;

  bool get ok => status >= 200 && status < 300;
}

typedef SyncTransport = Future<SyncResponse> Function(String method, Uri url, String token, Map<String, String> headers, Uint8List? body);

class SyncError implements Exception {
  SyncError(this.code, this.message, {this.status = 0});

  final String code, message;
  final int status;

  @override
  String toString() => 'SyncError($code: $message)';
}

/// local | idle | syncing | ok | unreachable | error – the PWA's states (offline is unreachable here)
class SyncStatus {
  String state = 'local', message = '', code = '';
  int pending = 0;
  int? lastSync;
  SyncFill? fill;
}

class Sync {
  Sync(this.r, {SyncTransport? transport, int Function()? clock, String? platform})
      : _send = transport ?? _http,
        _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        platform = platform ?? (Platform.isIOS ? 'iPhone' : Platform.isAndroid ? 'Android' : Platform.operatingSystem);

  final Reader r;
  final SyncTransport _send;
  final int Function() _now;
  /// what the device list of the other devices shows for this one
  final String platform;
  final status = SyncStatus();
  final _listeners = <void Function()>[];
  Future<void>? _running;
  bool _again = false;
  VaultKeys? _keys;

  void listen(void Function() fn) => _listeners.add(fn);

  void _emit(String state, [String message = '', String code = '']) {
    status
      ..state = state
      ..message = message
      ..code = code
      ..pending = r.pending
      ..lastSync = (r.kv['lastSync'] as num?)?.toInt()
      ..fill = syncFill((r.kv['syncSize'] as Map?)?['bytes'] as int?, (r.kv['syncSize'] as Map?)?['max'] as int?);
    for (final fn in List.of(_listeners)) {
      fn();
    }
  }

  bool get paired => isValidKey(r.kv['vaultKey']);

  Uri get _endpoint => Uri.parse(r.server.endsWith('/') ? r.server : '${r.server}/').resolve('api/sync');

  Future<void> init() async {
    await maintain();
    _emit(paired ? 'idle' : 'local');
  }

  /// = maintain: the same pruning as a sync round, at most daily; without pairing the outbox markers go too.
  Future<void> maintain({bool force = false}) async {
    final now = _now();
    if (!force && now - ((r.kv['lastMaintain'] as num?)?.toInt() ?? 0) < _maintainEveryMs) return;
    r.prune((x) => prunable(x, now));
    if (!paired) r.outboxClear();
    r.kv['lastMaintain'] = now;
    await r.persist();
  }

  /// = joinVault: everything of this device is merged into the group of [key]. [server] comes with a pairing link.
  Future<void> join(String key, {String server = ''}) async {
    if (!isValidKey(key)) throw SyncError('key', 'Invalid vault key.');
    if (server.isNotEmpty) await r.setServer(server);
    for (final k in ['etag', 'syncSize', 'deviceId', 'deviceKey', 'pubPins', 'revoked']) {
      r.kv.remove(k);
    }
    r.kv['vaultKey'] = key;
    r.outboxAll();
    await r.persist();
    return run();
  }

  /// = leaveVault: with announce, this device first leaves the device list of the others (best effort).
  Future<void> leave({bool announce = true}) async {
    final id = r.kv['deviceId'] as String?;
    if (announce && id != null && paired) {
      final cur = r.devices[id];
      if (cur != null) await r.putLocal([cur.copy(data: {...cur.data, 'r': 1}, updatedAt: nextStamp(cur, _now()))]);
      try {
        await _runOnce(leaving: true);
      } catch (_) {
        // INFO: offline – the others keep the entry until it is pruned
      }
    }
    for (final k in ['vaultKey', 'etag', 'syncSize', 'deviceId', 'deviceKey', 'pubPins', 'revoked']) {
      r.kv.remove(k);
    }
    r.outboxClear();
    _keys = null;
    await r.persist();
    _emit('local');
  }

  /// Concurrent calls are coalesced into one follow-up run.
  Future<void> run() {
    if (_running != null) {
      _again = true;
      return _running!;
    }
    return _running = _runOnce().whenComplete(() {
      _running = null;
      if (_again) {
        _again = false;
        run();
      }
    });
  }

  /// Set when the last run found this device removed by another one – the app tells the user once.
  bool removed = false;

  Future<void> _runOnce({bool leaving = false}) async {
    if (!paired) return _emit('local');
    _emit('syncing');
    try {
      var done = false;
      Object? result;
      for (var round = 0; round < _maxRounds && !done; round++) {
        result = await _round(await _deriveKeys(r.kv['vaultKey'] as String));
        if (result == 'removed') break;
        done = result == true;
      }
      if (result != 'removed' && !done) throw SyncError('conflict', 'Too many concurrent changes – will retry.');
      final id = r.kv['deviceId'] as String?;
      if (!leaving && (result == 'removed' || (id != null && r.devices[id]?.data['r'] != null))) {
        removed = true;
        return await leave(announce: false);
      }
      r.kv['lastSync'] = _now();
      await r.persist();
      _emit('ok');
    } on SocketException catch (e) {
      _emit('unreachable', e.message);
    } on TimeoutException {
      _emit('unreachable');
    } on HttpException catch (e) {
      _emit('unreachable', e.message);
    } on SyncError catch (e) {
      _emit('error', e.message, e.code);
    } on VaultError catch (e) {
      _emit('error', e.message, e.code);
    }
  }

  Future<VaultKeys> _deriveKeys(String key) async => _keys?.forKey == key ? _keys! : _keys = await deriveVaultKeys(key);

  Future<SyncResponse> _request(String method, String token, {Map<String, String> headers = const {}, Uint8List? body}) =>
      _send(method, _endpoint, token, headers, body).timeout(_timeout);

  /// true when in sync, false on a write conflict, 'removed' when a forward holds no key for this device.
  Future<Object> _round(VaultKeys keys) async {
    final etag = r.kv['etag'] as String?;
    final now = _now();
    final res = await _request('GET', keys.token, headers: {if (etag != null) 'If-None-Match': etag});

    String? remoteEtag;
    var remote = const <Object?>[];
    if (res.status == 304) {
      remoteEtag = etag;
    } else if (res.ok) {
      remoteEtag = res.headers['etag'];
      final (forward, data) = await open(keys.aes, res.body);
      if (forward) return _follow(data);
      _noteSize(res, res.body.length);
      remote = data is Map && data['records'] is List ? data['records'] as List : const [];
      r.applyRemote(remote, (x) => isCarried(x) || prunable(x, now), now);
      r.addCarried([
        for (final x in remote)
          if (validRecord(x, now) && isCarried(recFromJson(x as Map))) recFromJson(x),
      ], now - carryMs);
    } else if (res.status != 404) {
      throw _httpError(res);
    }

    // INFO: after the merge, so a name set on another device is kept
    await _touchDevice(now);
    final sent = r.outboxSnapshot();
    final carryAt = (r.kv['carryAt'] as num?)?.toInt() ?? 0;
    final carrySent = carryAt <= ((r.kv['carrySent'] as num?)?.toInt() ?? 0);
    List<Rec>? records;
    List<Rec>? carry;
    bool dirty;
    if (res.status == 304) {
      dirty = sent.isNotEmpty || !carrySent;
    } else {
      final inVault = <String, int>{
        for (final x in remote)
          if (validRecord(x, now)) '${(x as Map)['kind']}:${x['id']}': (x['updatedAt'] as num).toInt(),
      };
      records = r.prune((x) => prunable(x, now));
      carry = carried(r.entries.values, records, now);
      dirty = [...records, ...carry].any((x) => !((inVault['${x.kind}:${x.id}'] ?? -1) >= x.updatedAt));
    }

    if (!dirty) {
      if (records != null) _pinKeys(records);
      r.kv['etag'] = remoteEtag;
      r.outboxAck(sent);
      r.kv['carrySent'] = carryAt;
      await r.persist();
      return true;
    }

    records ??= r.prune((x) => prunable(x, now));
    carry ??= carried(r.entries.values, records, now);
    _pinKeys(records);
    final conditional = remoteEtag != null ? {'If-Match': remoteEtag} : {'If-None-Match': '*'};
    var put = await _put(keys, [...records, ...carry], now, conditional);
    // INFO: over the server limit – drop the oldest finished items and the unsorted posts, try once more
    if (put.status == 413) {
      final drop = shrinkDrop(records, put.size);
      records = r.prune((x) => drop.contains('${x.kind}:${x.id}'));
      put = await _put(keys, records, now, conditional);
    }
    // INFO: 410 = the location became a forward meanwhile – the next round follows it
    if (put.status == 412 || put.status == 410) {
      r.kv.remove('etag');
      return false;
    }
    if (!put.ok) throw _httpError(put);
    _noteSize(put, put.size);
    r.kv['etag'] = put.headers['etag'] ?? _jsonOf(put)['etag'];
    r.outboxAck(sent);
    r.kv['carrySent'] = carryAt;
    await r.persist();
    return true;
  }

  Future<SyncResponse> _put(VaultKeys keys, List<Rec> records, int now, Map<String, String> conditional) async {
    final body = await seal(keys.aes, snapshot(records, now));
    return (await _request('PUT', keys.token, headers: {'Content-Type': 'application/octet-stream', ...conditional}, body: body))..size = body.length;
  }

  Future<Object> _follow(Object? forward) async {
    final id = r.kv['deviceId'];
    final own = forward is Map && forward['envelopes'] is List ? (forward['envelopes'] as List).where((e) => e is Map && e['id'] == id).firstOrNull : null;
    final device = DeviceKey.fromJson(r.kv['deviceKey']);
    final key = own != null && device != null ? await unwrapKey(own, device) : null;
    if (key == null) return 'removed';
    r.kv['vaultKey'] = key;
    r.kv.remove('etag');
    r.outboxAll();
    await r.persist();
    return false;
  }

  /// Local only, never part of the sync data – the last size this device read or wrote.
  void _noteSize(SyncResponse res, int bytes) {
    final max = int.tryParse(res.headers['x-sync-max-bytes'] ?? '');
    r.kv['syncSize'] = {'bytes': bytes, 'max': max != null && max > 0 ? max : defaultMaxBytes};
  }

  /// = touchDevice: this device's record (with its public key) on the first sync, "seen" at most hourly.
  Future<void> _touchDevice(int now) async {
    var id = r.kv['deviceId'] as String?;
    if (id == null) r.kv['deviceId'] = id = b64uEncode(randomBytes(16));
    var key = DeviceKey.fromJson(r.kv['deviceKey']);
    if (key == null) r.kv['deviceKey'] = (key = await newDeviceKey()).toJson();
    final cur = r.devices[id];
    if (cur?.data['r'] != null || (cur != null && cur.data['pub'] == key.pub && now - ((cur.data['seen'] as num?)?.toInt() ?? 0) < _deviceTouchMs)) return;
    final name = cur?.data['name'];
    await r.putLocal([
      Rec('device', id, {
        'name': name is String && name.isNotEmpty ? name : platform,
        'platform': platform,
        'since': (cur?.data['since'] as num?)?.toInt() ?? now,
        'seen': now,
        'pub': key.pub,
      }, now),
    ]);
  }

  /// = pinKeys: trust on first use – the first public key seen for a device id is kept.
  void _pinKeys(List<Rec> records) {
    final pins = Map<String, Object?>.from(r.kv['pubPins'] as Map? ?? const {});
    for (final x in records) {
      if (x.kind == 'device' && x.data['pub'] is String && !pins.containsKey(x.id)) pins[x.id] = x.data['pub'];
    }
    r.kv['pubPins'] = pins;
  }

  Map<String, Object?> _jsonOf(SyncResponse res) {
    try {
      final j = jsonDecode(utf8.decode(res.body));
      return j is Map<String, Object?> ? j : const {};
    } catch (_) {
      return const {};
    }
  }

  SyncError _httpError(SyncResponse res) {
    final e = _jsonOf(res)['error'];
    final m = e is Map ? e : const {};
    return SyncError((m['code'] as String?) ?? '', (m['message'] as String?) ?? 'Sync server answered HTTP ${res.status}', status: res.status);
  }
}

final _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);

Future<SyncResponse> _http(String method, Uri url, String token, Map<String, String> headers, Uint8List? body) async {
  final req = await _client.openUrl(method, url);
  req.followRedirects = false;
  req.headers.set('Authorization', 'Bearer $token');
  headers.forEach(req.headers.set);
  if (body != null) {
    req.contentLength = body.length;
    req.add(body);
  }
  final res = await req.close();
  final out = BytesBuilder(copy: false);
  await for (final chunk in res) {
    if (out.length + chunk.length > _maxBodyBytes) throw SyncError('format', 'Vault too large.');
    out.add(chunk);
  }
  final h = <String, String>{};
  res.headers.forEach((name, values) => h[name.toLowerCase()] = values.join(', '));
  return SyncResponse(res.statusCode, h, out.takeBytes());
}
