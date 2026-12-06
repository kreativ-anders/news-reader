// Gherkin: gherkin/mobile_app.feature
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/i18n.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the app texts are the PWA texts (run tool/copy_i18n.dart)', () {
    for (final l in languages) {
      expect(File('assets/i18n/$l.json').readAsStringSync(), File('../app/i18n/$l.json').readAsStringSync(), reason: '$l.json');
    }
  });

  test('plurals, placeholders and markup follow app/js/i18n.js', () async {
    final en = await I18n.load('en');
    expect(en.t('inbox.count', {'n': 1}), '1 new post – read now, later or not interested?');
    expect(en.t('feeds.following', {'n': 2, 'title': '<b>X</b>'}), 'Now following <b>X</b> – 2 posts found.');
    final fr = await I18n.load('fr');
    expect(fr.t('feeds.count', {'n': 0}), fr.t('feeds.count', {'n': 1}).replaceFirst('1', '0'));
    expect((await I18n.load('xx')).lang, 'en');
    expect(I18n.pick(['nl', 'de', 'en']), 'de');
  });
}
