// Gherkin: gherkin/mobile_app.feature
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/collector.dart';
import 'package:news_reader/core/feed_id.dart';
import 'package:news_reader/core/reader.dart';
import 'package:news_reader/core/store.dart';

import 'support/fake.dart';

void main() {
  const url = 'https://example.com/feed';

  test('following a feed fills the Inbox with the last 14 days, newest first', () async {
    final (r, _) = await makeReader(FakeCollector({url: feedResponse('Example – RSS Feed', 20)}));
    final res = await r.follow('example.com/feed');
    expect(res.title, 'Example');
    expect(r.feeds.keys.single, feedId(url));
    final inbox = r.inbox();
    expect(inbox.length, 15); // INFO: day 0 … day 14
    expect(inbox.first.id, 'e0');
    expect(inbox.map((p) => p.time).toList(), [...inbox.map((p) => p.time)]..sort((a, b) => b - a));
  });

  test('a quiet feed still shows its newest 3 posts', () async {
    final (r, _) = await makeReader(FakeCollector({url: feedResponse('Quiet', 5, every: 30 * 86400000)}));
    await r.follow(url);
    expect(r.inbox().length, 3);
  });

  test('invalid addresses and feeds followed twice are refused', () async {
    final (r, _) = await makeReader(FakeCollector({url: feedResponse('X', 1)}));
    expect(() => r.follow('ftp://x'), throwsA(isA<ReaderError>().having((e) => e.key, 'key', 'err.invalid_url')));
    await r.follow(url);
    expect(() => r.follow(url), throwsA(isA<ReaderError>().having((e) => e.key, 'key', 'err.already_following')));
  });

  test('server errors keep their code', () async {
    final (r, _) = await makeReader(FakeCollector({url: CollectorError('PLATFORM_NO_FEED')}));
    expect(() => r.follow(url), throwsA(isA<CollectorError>().having((e) => e.code, 'code', 'PLATFORM_NO_FEED')));
    expect(r.feeds, isEmpty);
  });

  test('posts move only by decision, and undo puts them back', () async {
    final (r, _) = await makeReader(FakeCollector({url: feedResponse('X', 3)}));
    await r.follow(url);
    final before = await r.setState(['e0'], 'later');
    expect(r.inbox().map((p) => p.id), ['e1', 'e2']);
    expect(r.itemsIn('later').single.title, 'Post 0');
    await r.setState(['e1'], 'dismissed');
    await r.setState(['e2'], 'done');
    expect(r.itemsIn('dismissed').single.id, 'e1');
    expect(r.itemsIn('done').single.id, 'e2');
    await r.restore(['e0'], before);
    expect(r.inbox().map((p) => p.id), ['e0']);
  });

  test('item records keep a snapshot in the PWA shape', () async {
    final (r, _) = await makeReader(FakeCollector({url: feedResponse('X', 1)}));
    await r.follow(url);
    await r.setState(['e0'], 'later');
    final rec = r.items['e0']!.toJson();
    expect(rec['kind'], 'item');
    expect(rec['data'], {'s': 'later', 't': 'Post 0', 'u': 'https://example.com/e0', 'f': feedId(url), 'p': iso(now)});
    expect(rec['updatedAt'], now);
  });

  test('Later stays complete after the feed is unfollowed', () async {
    final (r, _) = await makeReader(FakeCollector({url: feedResponse('X', 2)}));
    await r.follow(url);
    await r.setState(['e0'], 'later');
    await r.unfollow(feedId(url));
    expect(r.liveFeeds, isEmpty);
    expect(r.feeds[feedId(url)]!.data, {'url': url, 'title': 'X', 'd': 1});
    expect(r.inbox(), isEmpty);
    expect(r.itemsIn('later').single.url, 'https://example.com/e0');
  });

  test('refresh adds new posts and remembers failures per feed', () async {
    final answers = <String, Object>{url: feedResponse('X', 1)};
    final (r, _) = await makeReader(FakeCollector(answers));
    await r.follow(url);
    answers[url] = feedResponse('X', 1, prefix: 'n');
    expect(await r.refresh(), 0);
    expect(r.inbox().map((p) => p.id), containsAll(['e0', 'n0']));
    answers[url] = CollectorError('UPSTREAM_FETCH_FAILED');
    expect(await r.refresh(), 1);
    expect(r.failed[feedId(url)]!.code, 'UPSTREAM_FETCH_FAILED');
  });

  test('everything survives a restart', () async {
    final (r, dir) = await makeReader(FakeCollector({url: feedResponse('X', 2)}));
    await r.follow(url);
    await r.setState(['e1'], 'later');
    await r.setKv('lang', 'de');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final again = Reader(Store(dir), FakeCollector({}), clock: () => now);
    await again.load();
    expect(again.inbox().map((p) => p.id), ['e0']);
    expect(again.itemsIn('later').single.id, 'e1');
    expect(again.kv['lang'], 'de');
  });

  test('a damaged file is kept aside, not overwritten', () async {
    final dir = await Directory.systemTemp.createTemp('news-test-');
    File('${dir.path}/news.json').writeAsStringSync('{broken');
    final s = await Store(dir).load();
    expect(s.records, isEmpty);
    expect(dir.listSync().map((f) => f.path).any((p) => p.contains('news.json.broken-')), isTrue);
  });

  test('a custom server must be a web address', () async {
    final (r, _) = await makeReader(FakeCollector({}));
    expect(r.server, defaultServer);
    await r.setServer('my.server.test/news');
    expect(r.server, 'https://my.server.test/news');
    expect(() => r.setServer('javascript:alert(1)'), throwsA(isA<ReaderError>()));
    await r.setServer('');
    expect(r.server, defaultServer);
  });

  test('filters and counts per source, like the PWA', () async {
    final (r, _) = await makeReader(FakeCollector({
      url: feedResponse('A', 3),
      'https://b.example/feed': feedResponse('B', 2, prefix: 'b'),
    }));
    await r.follow(url, folder: 'Tech');
    await r.follow('https://b.example/feed');
    final a = feedId(url), b = feedId('https://b.example/feed');
    expect(r.folders, ['Tech']);
    expect(r.perFeed('inbox'), {a: 3, b: 2});
    expect(r.postsIn('inbox', 'g:Tech').map((p) => p.id), ['e0', 'e1', 'e2']);
    expect(r.postsIn('inbox', b).map((p) => p.id), ['b0', 'b1']);
    expect([r.filterName('g:Tech'), r.filterName(b)], ['Tech', 'B']);
    await r.setState(['b0'], 'later');
    expect(r.perFeed('later'), {b: 1});
  });

  test('search finds views, folders, feeds and posts – accents and case do not matter, titles first', () async {
    final (r, _) = await makeReader(FakeCollector({
      url: {
        'source': {'title': 'Café Blog'},
        'entries': [
          {'id': 'x', 'url': 'https://example.com/x', 'title': 'Other', 'summary': 'about résumé', 'publishedAt': iso(now)},
          {'id': 'y', 'url': 'https://example.com/y', 'title': 'Résumé tips', 'publishedAt': iso(now - 86400000)},
        ],
      },
    }));
    await r.follow(url, folder: 'Écrits');
    String t(String k) => const {'nav.inbox': 'Inbox', 'nav.later': 'Later', 'nav.done': 'Done', 'nav.feeds': 'Feeds', 'app.settings': 'Settings', 'pal.folder': 'Folder'}[k] ?? k;
    expect(r.search('', t).map((h) => h.kind), ['view', 'view', 'view', 'view', 'view', 'filter', 'filter']);
    expect(r.search('ecr', t).single.id, 'g:Écrits');
    expect(r.search('CAFE', t).single.label, 'Café Blog');
    final posts = r.search('resume', t);
    expect(posts.map((h) => h.id), ['y', 'x']);
    expect(posts.first.sub, 'Café Blog · Inbox');
    await r.setState(['y'], 'dismissed');
    expect(r.search('tips', t).single.sub, 'Café Blog · views.done.show_dismissed');
  });
}
