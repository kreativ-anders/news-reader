// Gherkin: gherkin/mobile_app.feature
import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/collector.dart';
import 'package:news_reader/core/feed_id.dart';
import 'package:news_reader/core/opml.dart';

import 'support/fake.dart';

const opml = '''<?xml version="1.0" encoding="UTF-8"?>
<opml version="2.0">
  <head><title>Export &amp; more</title></head>
  <body>
    <!-- <outline xmlUrl="https://commented.out/feed"/> -->
    <outline text="Tech &amp; Code" title="Tech &amp; Code">
      <outline type="rss" text="A &gt; B" title="A &gt; B" xmlUrl="https://a.example/feed?x=1&amp;y=2"/>
      <outline type="rss" text='Single' xmlurl='https://b.example/rss'></outline>
    </outline>
    <outline type="rss" text="Top level" xmlUrl="https://c.example/feed"/>
    <outline type="link" text="Only url" url="https://d.example/"/>
    <outline text="Empty folder"></outline>
    <outline type="rss" text="&#228;&#x20AC;" xmlUrl="https://e.example/"/>
  </body>
</opml>''';

void main() {
  test('reads feeds with the folder of their enclosing outline, like parseOpml in the PWA', () {
    final list = parseOpml(opml);
    expect([for (final f in list) [f.url, f.title, f.folder]], [
      ['https://a.example/feed?x=1&y=2', 'A > B', 'Tech & Code'],
      ['https://b.example/rss', 'Single', 'Tech & Code'],
      ['https://c.example/feed', 'Top level', ''],
      ['https://d.example/', 'Only url', ''],
      ['https://e.example/', 'ä€', ''],
    ]);
  });

  test('refuses text that is not OPML', () {
    expect(() => parseOpml('<html><body>no</body></html>'), throwsFormatException);
    expect(() => parseOpml(''), throwsFormatException);
  });

  test('imports new feeds with title and folder, skips followed and doubled ones', () async {
    final (r, _) = await makeReader(FakeCollector({
      'https://a.example/feed': feedResponse('Source title', 2, prefix: 'a'),
      'https://c.example/feed': feedResponse('C', 1, prefix: 'c'),
      'https://d.example/': CollectorError('BUSY'),
      'https://e.example/': CollectorError('PLATFORM_NO_FEED'),
    }));
    await r.follow('https://c.example/feed');
    final steps = <String>[];
    final res = await r.importOpml([
      OpmlFeed('https://a.example/feed', 'From file', 'Tech'),
      OpmlFeed('a.example/feed', 'Twice', ''),
      OpmlFeed('https://c.example/feed', 'Followed', ''),
      OpmlFeed('https://d.example/', '', 'Later'),
      OpmlFeed('https://e.example/', '', ''),
      OpmlFeed('not a url', '', ''),
    ], progress: (d, n) => steps.add('$d/$n'));
    expect([res.found, res.todo], [6, 4]);
    expect(steps.last, '4/4');
    // INFO: like the PWA, an address that only looks wrong is tried and then reported with its reason
    expect(res.failed.keys, unorderedEquals(['https://e.example/', 'not a url']));

    final a = r.feeds[feedId('https://a.example/feed')]!;
    expect([a.str('title'), a.data['g']], ['From file', 'Tech']);
    expect(r.inbox().map((p) => p.id), containsAll(['a0', 'a1']));
    // INFO: a busy server does not stop the import – the feed is there and the next refresh fills it
    final d = r.feeds[feedId('https://d.example/')]!;
    expect([d.str('title'), d.data['g']], ['d.example', 'Later']);
    expect(r.failed[d.id]?.code, 'BUSY');
    expect(r.feeds.containsKey(feedId('https://e.example/')), isFalse);
  });

  test('a folder name is cut to 60 characters', () async {
    final (r, _) = await makeReader(FakeCollector({'https://a.example/feed': feedResponse('A', 1)}));
    await r.importOpml([OpmlFeed('https://a.example/feed', '', '  ${'x' * 80}  ')]);
    expect((r.feeds.values.single.data['g'] as String).length, 60);
  });
}
