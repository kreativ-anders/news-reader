// INFO: port of app/js/feeds.js (normalizeUrl, extractUrl, feedId, cleanTitle). feedId() is part of the sync format:
//       it must stay bit-identical to the PWA, or a synced feed shows up twice. gherkin/executable/feed_identity.feature
//       runs against both implementations.

final _scheme = RegExp(r'^[a-z][a-z0-9+.-]*://', caseSensitive: false);

String normalizeUrl(String? input) {
  var url = (input ?? '').trim();
  if (url.isEmpty) return '';
  if (!_scheme.hasMatch(url)) url = 'https://$url';
  final Uri u;
  try {
    u = Uri.parse(url);
  } on FormatException {
    return '';
  }
  if (u.scheme != 'http' && u.scheme != 'https') return '';
  if (u.host.isEmpty) return '';
  // INFO: WHATWG URLs always carry a path – "https://example.com" becomes "https://example.com/"
  final clean = u.removeFragment().replace(host: u.host.toLowerCase(), path: u.path.isEmpty ? '/' : u.path);
  return clean.toString();
}

/// Same as httpUrl() in app/js/util.js: only http(s) addresses get through.
String httpUrl(Object? url) {
  if (url is! String || url.isEmpty) return '';
  final u = Uri.tryParse(url);
  if (u == null || (u.scheme != 'http' && u.scheme != 'https') || u.host.isEmpty) return '';
  return u.toString();
}

String hostOf(String url) => (Uri.tryParse(url)?.host ?? '').replaceFirst(RegExp(r'^www\.'), '');

final _link = RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false);
final _trailing = RegExp(r'[).,;!?]+$');

// INFO: Android share sheets put the link into "text"
String extractUrl(String? text) {
  final m = _link.firstMatch(text ?? '');
  return m == null ? '' : m.group(0)!.replaceFirst(_trailing, '');
}

int _imul(int a, int b) => (a * b) & 0xFFFFFFFF;

// INFO: cyrb53 of the normalised URL over UTF-16 code units, like String.charCodeAt() in JS
String feedId(String url) {
  final str = normalizeUrl(url).replaceFirst(RegExp(r'/$'), '');
  var h1 = 0xdeadbeef, h2 = 0x41c6ce57;
  for (final ch in str.codeUnits) {
    h1 = _imul(h1 ^ ch, 2654435761);
    h2 = _imul(h2 ^ ch, 1597334677);
  }
  h1 = _imul(h1 ^ (h1 >> 16), 2246822507) ^ _imul(h2 ^ (h2 >> 13), 3266489909);
  h2 = _imul(h2 ^ (h2 >> 16), 2246822507) ^ _imul(h1 ^ (h1 >> 13), 3266489909);
  return 'f${(4294967296 * (0x1FFFFF & h2) + h1).toRadixString(36)}';
}

// INFO: platform wording around the real name, e.g. "Stories by Jane Doe on Medium" → "Jane Doe"
final _titleNoise = [
  RegExp(r'^stories by (.+?) on medium$', caseSensitive: false),
  RegExp(r'^(.+?) (?:on|[-–|]) medium$', caseSensitive: false),
  RegExp(r'^(?:rss|atom)(?: feed)?\s*[-–|:»]\s*(.+)$', caseSensitive: false),
  RegExp(r'^(.+?)\s*[-–|:»]\s*(?:(?:rss|atom)(?: ?feed)?|feed|news ?feed)$', caseSensitive: false),
  RegExp(r'^(.+?) (?:rss|atom) feed$', caseSensitive: false),
];

String cleanTitle(String? title) {
  final s = (title ?? '').trim();
  for (final re in _titleNoise) {
    final m = re.firstMatch(s);
    if (m != null && m.group(1)!.trim().length >= 2) return m.group(1)!.trim();
  }
  return s;
}
