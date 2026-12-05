// Gherkin: gherkin/executable/feed_identity.feature
import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/feed_id.dart';

import 'support/gherkin.dart';

void main() {
  final s = Steps();
  var out = '';

  s.step('I normalise the address {string}', (a) => out = normalizeUrl(a[0]));
  s.step('the address is {string}', (a) => expect(out, a[0]));
  s.step('the address is empty', (_) => expect(out, ''));
  s.step('I extract the link from {string}', (a) => out = extractUrl(a[0]));
  s.step('the link is {string}', (a) => expect(out, a[0]));
  s.step('the link is empty', (_) => expect(out, ''));
  s.step('the feed id of {string} is {string}', (a) => expect(feedId(a[0]), a[1]));
  s.step('the feed ids of {string} and {string} differ', (a) => expect(feedId(a[0]), isNot(feedId(a[1]))));
  s.step('the feed id of {string} looks like a feed id', (a) => expect(feedId(a[0]), matches(RegExp(r'^f[0-9a-z]+$'))));
  s.step('I clean the feed title {string}', (a) => out = cleanTitle(a[0]));
  s.step('the title is {string}', (a) => expect(out, a[0]));

  s.run('../gherkin/executable/feed_identity.feature');

  // INFO: ids the PWA computed (node, app/js/feeds.js) – non-ASCII and long addresses exercise the 32-bit maths
  test('feed ids match the PWA beyond the spec', () {
    const pwa = {
      'https://www.tagesschau.de/xml/rss2/': 'ftieqppv6tr',
      'https://blog.example.org/ümlaut/feed?x=1&y=ä': 'f1lyx2l3zp6b',
      'https://example.com/%E2%82%AC': 'f1q2siir9rsx',
    };
    pwa.forEach((url, id) => expect(feedId(url), id, reason: url));
    expect(feedId('https://a.test/${'x' * 300}'), 'f1d7uqlsb52n');
  });
}
