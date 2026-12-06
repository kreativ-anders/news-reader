import 'dart:convert';

import 'package:flutter/services.dart';

// INFO: the app's texts come from app/i18n/*.json, the PWA's single source (copied by tool/copy_i18n.dart, checked by
//       test/i18n_test.dart). Same rules as app/js/i18n.js: "{name}" placeholders, "x_one" / "x_other" when n is a
//       number, English as fallback. A few texts carry markup for the web; it is dropped here.

const languages = ['en', 'de', 'fr', 'it', 'es'];

class I18n {
  I18n(this.lang, this._texts, this._fallback);

  final String lang;
  final Map<String, Object?> _texts, _fallback;

  static Future<I18n> load(String lang) async {
    if (!languages.contains(lang)) lang = 'en';
    Future<Map<String, Object?>> read(String l) async => jsonDecode(await rootBundle.loadString('assets/i18n/$l.json')) as Map<String, Object?>;
    final en = await read('en');
    return I18n(lang, lang == 'en' ? en : await read(lang), en);
  }

  static String pick(List<String> preferred) {
    for (final l in preferred) {
      if (languages.contains(l)) return l;
    }
    return 'en';
  }

  String? _lookup(Map<String, Object?> m, String key) {
    Object? v = m;
    for (final part in key.split('.')) {
      v = v is Map ? v[part] : null;
    }
    return v is String ? v : null;
  }

  String _plural(int n) => (lang == 'fr' ? n == 0 || n == 1 : n == 1) ? 'one' : 'other';

  String t(String key, [Map<String, Object> vars = const {}]) {
    String? find(String k) => _lookup(_texts, k) ?? _lookup(_fallback, k);
    final n = vars['n'];
    final s = (n is int ? find('${key}_${_plural(n)}') ?? find('${key}_other') : null) ?? find(key) ?? key;
    return plain(s).replaceAllMapped(RegExp(r'\{(\w+)\}'), (m) => vars[m[1]]?.toString() ?? m[0]!);
  }

  // INFO: translation files are first-party; feed data only ever comes in through vars, after the markup is gone
  static String plain(String s) => s
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
}
