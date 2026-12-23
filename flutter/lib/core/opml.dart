// INFO: OPML import with the rules of parseOpml() in app/js/feeds.js: every outline with xmlUrl (or url) is a
//       feed, its folder is the title of the nearest enclosing outline. Dart has no XML parser in the SDK, so this
//       reads only outline tags – enough for OPML, and bounded by the file size the UI accepts.

const maxOpmlBytes = 2 << 20;

class OpmlFeed {
  OpmlFeed(this.url, this.title, this.folder);

  final String url, title, folder;
}

final _comment = RegExp(r'<!--[\s\S]*?-->');
final _tag = RegExp(r'<(/?)outline\b((?:[^>"\x27]|"[^"]*"|\x27[^\x27]*\x27)*?)(/?)>', caseSensitive: false);
final _attr = RegExp(r'([\w:.-]+)\s*=\s*(?:"([^"]*)"|\x27([^\x27]*)\x27)');
final _entity = RegExp(r'&(#x[0-9a-fA-F]+|#[0-9]+|amp|lt|gt|quot|apos);');
const _named = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"};

String _decode(String s) => s.replaceAllMapped(_entity, (m) {
      final e = m[1]!;
      if (!e.startsWith('#')) return _named[e]!;
      final code = e.startsWith('#x') ? int.tryParse(e.substring(2), radix: 16) : int.tryParse(e.substring(1));
      return code == null || code > 0x10ffff ? '' : String.fromCharCode(code);
    });

/// Throws a FormatException when the text is not an OPML file.
List<OpmlFeed> parseOpml(String text) {
  final body = text.replaceAll(_comment, '');
  if (!RegExp(r'<opml\b', caseSensitive: false).hasMatch(body)) throw const FormatException('not OPML');
  final open = <String>[];
  final feeds = <OpmlFeed>[];
  for (final m in _tag.allMatches(body)) {
    if (m[1] == '/') {
      if (open.isNotEmpty) open.removeLast();
      continue;
    }
    final a = {for (final x in _attr.allMatches(m[2]!)) x[1]!.toLowerCase(): _decode(x[2] ?? x[3] ?? '')};
    final title = a['title']?.isNotEmpty == true ? a['title']! : (a['text'] ?? '');
    final url = a['xmlurl']?.isNotEmpty == true ? a['xmlurl']! : (a['url'] ?? '');
    if (url.isNotEmpty) feeds.add(OpmlFeed(url, title, open.isEmpty ? '' : open.last.trim()));
    if (m[3] != '/') open.add(title);
  }
  return feeds;
}
