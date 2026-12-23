import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:webcrypto/webcrypto.dart';

// INFO: the sealing of app/js/sync.js, byte for byte (tests/fixtures/sync/vectors.json proves it both ways):
//       vault key (32 random bytes, never sent) ─ HKDF-SHA256 "auth" → bearer token, "enc" → AES-256-GCM key.
//       Blob = magic "NRS1" (snapshot) or "NRF1" (forward) + flags (1 = gzip) + 12-byte IV + ciphertext with tag.
//       A forward wraps the new vault key per device: ephemeral-static ECDH P-256 → HKDF "wrap <id>" → AES-GCM.

const _magic = [0x4e, 0x52, 0x53, 0x31];
const _magicForward = [0x4e, 0x52, 0x46, 0x31];
const _flagGzip = 1;
final _aad = utf8.encode('newsreader-sync-v1');
final _aadForward = utf8.encode('newsreader-sync-v1 forward');
const maxPlainBytes = 32 << 20;

class VaultError implements Exception {
  VaultError(this.code, this.message);

  /// format | decrypt – the PWA's codes
  final String code, message;

  @override
  String toString() => 'VaultError($code: $message)';
}

String b64uEncode(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

Uint8List b64uDecode(String s) => base64Url.decode(s.padRight(s.length + (4 - s.length % 4) % 4, '='));

bool isValidKey(Object? key) => key is String && RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(key);

Uint8List randomBytes(int n) {
  final b = Uint8List(n);
  fillRandomBytes(b);
  return b;
}

String randomKey() => b64uEncode(randomBytes(32));

Future<Uint8List> _hkdf(List<int> secret, String info) async =>
    (await HkdfSecretKey.importRawKey(secret)).deriveBits(256, Hash.sha256, const <int>[], utf8.encode('newsreader-sync-v1 $info'));

class VaultKeys {
  VaultKeys(this.forKey, this.token, this.aes);

  final String forKey, token;
  final AesGcmSecretKey aes;
}

Future<VaultKeys> deriveVaultKeys(String key) async {
  final raw = b64uDecode(key);
  return VaultKeys(key, b64uEncode(await _hkdf(raw, 'auth')), await AesGcmSecretKey.importRawKey(await _hkdf(raw, 'enc')));
}

/// Seals a JSON value as a snapshot, or as a forward to a new key.
Future<Uint8List> seal(AesGcmSecretKey aes, Object? data, {bool forward = false}) async {
  final plain = gzip.encode(utf8.encode(jsonEncode(data)));
  final iv = randomBytes(12);
  final ct = await aes.encryptBytes(plain, iv, additionalData: forward ? _aadForward : _aad);
  return Uint8List.fromList([...(forward ? _magicForward : _magic), _flagGzip, ...iv, ...ct]);
}

/// Opens a blob: (forward?, data). Throws VaultError for an unknown format or a wrong key.
Future<(bool, Object?)> open(AesGcmSecretKey aes, Uint8List buf) async {
  bool starts(List<int> m) => buf.length >= 4 && [for (var i = 0; i < 4; i++) buf[i] == m[i]].every((x) => x);
  final forward = starts(_magicForward);
  if (buf.length < 33 || (!forward && !starts(_magic))) throw VaultError('format', 'Unknown vault format on the server.');
  List<int> plain;
  try {
    plain = await aes.decryptBytes(buf.sublist(17), buf.sublist(5, 17), additionalData: forward ? _aadForward : _aad);
  } catch (_) {
    throw VaultError('decrypt', 'Vault could not be decrypted – wrong key or damaged data.');
  }
  if (buf[4] & _flagGzip != 0) plain = gunzip(plain);
  try {
    return (forward, jsonDecode(utf8.decode(plain)));
  } on FormatException {
    throw VaultError('format', 'Unknown vault format on the server.');
  }
}

/// = gunzip in sync.js: counted while inflating – a small gzip bomb must not exhaust memory.
List<int> gunzip(List<int> bytes, {int max = maxPlainBytes}) {
  final out = BytesBuilder(copy: false);
  final counting = _Counting(out, max);
  try {
    final inflate = ZLibDecoder(gzip: true).startChunkedConversion(counting);
    inflate.add(bytes);
    inflate.close();
  } on VaultError {
    rethrow;
  } catch (_) {
    throw VaultError('format', 'Unknown vault format on the server.');
  }
  return out.takeBytes();
}

class _Counting implements Sink<List<int>> {
  _Counting(this.out, this.max);

  final BytesBuilder out;
  final int max;

  @override
  void add(List<int> chunk) {
    if (out.length + chunk.length > max) throw VaultError('format', 'Vault too large after decompression.');
    out.add(chunk);
  }

  @override
  void close() {}
}

// ── Device keys and wrapped vault keys (forwards after a device was removed) ─────────────────────────

class DeviceKey {
  DeviceKey(this.pkcs8, this.pub);

  /// private key (PKCS#8) and public key (raw, uncompressed point) – base64url, kept on this device only
  final String pkcs8, pub;

  Map<String, Object?> toJson() => {'pkcs8': pkcs8, 'pub': pub};

  static DeviceKey? fromJson(Object? j) =>
      j is Map && j['pkcs8'] is String && j['pub'] is String ? DeviceKey(j['pkcs8'] as String, j['pub'] as String) : null;
}

Future<DeviceKey> newDeviceKey() async {
  final kp = await EcdhPrivateKey.generateKey(EllipticCurve.p256);
  return DeviceKey(b64uEncode(await kp.privateKey.exportPkcs8Key()), b64uEncode(await kp.publicKey.exportRawKey()));
}

Future<AesGcmSecretKey> _wrapSecret(List<int> shared, String id) async => AesGcmSecretKey.importRawKey(await _hkdf(shared, 'wrap $id'));

/// = wrapKey: the vault key for device [id], readable only with its private key.
Future<Map<String, String>> wrapKey(String vaultKey, String id, String pub) async {
  final peer = await EcdhPublicKey.importRawKey(b64uDecode(pub), EllipticCurve.p256);
  final eph = await EcdhPrivateKey.generateKey(EllipticCurve.p256);
  final aes = await _wrapSecret(await eph.privateKey.deriveBits(256, peer), id);
  final iv = randomBytes(12);
  final ct = await aes.encryptBytes(b64uDecode(vaultKey), iv, additionalData: utf8.encode(id));
  return {'id': id, 'epk': b64uEncode(await eph.publicKey.exportRawKey()), 'iv': b64uEncode(iv), 'ct': b64uEncode(ct)};
}

/// = unwrapKey: null when the envelope is not for this key or damaged.
Future<String?> unwrapKey(Object? env, DeviceKey own) async {
  try {
    if (env is! Map) return null;
    final id = env['id'] as String;
    final priv = await EcdhPrivateKey.importPkcs8Key(b64uDecode(own.pkcs8), EllipticCurve.p256);
    final epk = await EcdhPublicKey.importRawKey(b64uDecode(env['epk'] as String), EllipticCurve.p256);
    final aes = await _wrapSecret(await priv.deriveBits(256, epk), id);
    final raw = await aes.decryptBytes(b64uDecode(env['ct'] as String), b64uDecode(env['iv'] as String), additionalData: utf8.encode(id));
    final key = b64uEncode(raw);
    return isValidKey(key) ? key : null;
  } catch (_) {
    return null;
  }
}
