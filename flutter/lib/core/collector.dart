import 'dart:async';
import 'dart:convert';
import 'dart:io';

// INFO: client for GET /api/collect – the same server, cache and privacy as the PWA (app/js/feeds.js fetchFeed).
//       The device fallback (error.clientTry) is left out: fetching sources directly would show the device's IP to
//       every source, which is an open decision for the native app (issue #3).

const defaultServer = 'https://news-reader.app/';
const _maxBytes = 8 << 20;
const _timeout = Duration(seconds: 60);

class CollectorError implements Exception {
  CollectorError(this.code, {this.message = '', this.status = 0, this.retryAfter = 0});

  final String code, message;
  final int status, retryAfter;

  @override
  String toString() => 'CollectorError($code${message.isEmpty ? '' : ': $message'})';
}

class Collector {
  Collector({HttpClient? client}) : _given = client;

  final HttpClient? _given;
  late final HttpClient _client = _given ?? (HttpClient()..connectionTimeout = const Duration(seconds: 15));

  Future<Map<String, Object?>> collect(String server, String url, {bool refresh = false}) async {
    final base = Uri.parse(server.endsWith('/') ? server : '$server/');
    final api = base.resolve('api/collect').replace(queryParameters: {'url': url, if (refresh) 'refresh': '1'});
    try {
      return await _get(api).timeout(_timeout);
    } on TimeoutException {
      throw CollectorError('TIMEOUT');
    } on SocketException {
      throw CollectorError('UNREACHABLE');
    } on HandshakeException {
      throw CollectorError('UNREACHABLE');
    } on HttpException {
      throw CollectorError('UNREACHABLE');
    }
  }

  Future<Map<String, Object?>> _get(Uri api) async {
    final req = await _client.getUrl(api);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    req.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    final res = await req.close();
    final bytes = <int>[];
    await for (final chunk in res) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBytes) throw CollectorError('UPSTREAM_TOO_LARGE');
    }
    Object? body;
    try {
      body = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      body = null;
    }
    final map = body is Map ? Map<String, Object?>.from(body) : null;
    if (res.statusCode >= 200 && res.statusCode < 300 && map != null && map['error'] == null) return map;
    final e = map?['error'] is Map ? Map<String, Object?>.from(map!['error'] as Map) : const <String, Object?>{};
    throw CollectorError(
      (e['code'] as String?) ?? 'HTTP_${res.statusCode}',
      message: (e['message'] as String?) ?? '',
      status: (e['upstreamStatus'] as num?)?.toInt() ?? 0,
      retryAfter: int.tryParse(res.headers.value('retry-after') ?? '') ?? 0,
    );
  }
}
