import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:news_reader/core/sync.dart';

/// The rules of src/sync.php in memory: one sealed blob per token, ETags, 304/404/410/412/413, X-Sync-Max-Bytes.
class SyncServer {
  SyncServer({this.maxBytes = 1000000});

  int maxBytes;
  final blobs = <String, Uint8List>{};
  final log = <String>[];
  /// set to make every request fail like a lost connection
  bool down = false;

  static String etagOf(Uint8List b) => '"${b.fold<int>(17, (h, x) => (h * 31 + x) & 0x3fffffff).toRadixString(16)}-${b.length}"';

  SyncResponse _json(int status, Map<String, Object?> body, [Map<String, String> h = const {}]) =>
      SyncResponse(status, {'x-sync-max-bytes': '$maxBytes', ...h}, Uint8List.fromList(utf8.encode(jsonEncode(body))));

  SyncResponse _error(int status, String code, [Map<String, String> h = const {}]) => _json(status, {'error': {'code': code, 'message': code}}, h);

  Future<SyncResponse> call(String method, Uri url, String token, Map<String, String> headers, Uint8List? body) async {
    if (down) throw const SocketException('Connection refused');
    log.add(method);
    final stored = blobs[token];
    if (method == 'GET') {
      if (stored == null) return _error(404, 'NOT_FOUND');
      final etag = etagOf(stored);
      if (headers['If-None-Match'] == etag) return SyncResponse(304, {'etag': etag, 'x-sync-max-bytes': '$maxBytes'}, Uint8List(0));
      return SyncResponse(200, {'etag': etag, 'x-sync-max-bytes': '$maxBytes'}, stored);
    }
    final ifMatch = headers['If-Match'] ?? '', ifNone = headers['If-None-Match'] ?? '';
    if (ifMatch.isEmpty && ifNone != '*') return _error(428, 'PRECONDITION_REQUIRED');
    if (body!.length > maxBytes) return _error(413, 'PAYLOAD_TOO_LARGE');
    if (stored != null && String.fromCharCodes(stored.sublist(0, 4)) == 'NRF1') return _error(410, 'FORWARDED');
    if (ifNone == '*' && stored != null) return _error(412, 'CONFLICT', {'etag': etagOf(stored)});
    if (ifMatch.isNotEmpty && (stored == null || etagOf(stored) != ifMatch)) return _error(412, 'CONFLICT');
    blobs[token] = body;
    final etag = etagOf(body);
    return _json(stored == null ? 201 : 200, {'ok': true, 'etag': etag, 'bytes': body.length}, {'etag': etag});
  }
}
