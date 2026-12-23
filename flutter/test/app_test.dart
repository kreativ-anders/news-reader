// Gherkin: gherkin/mobile_app.feature
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/i18n.dart';
import 'package:news_reader/main.dart';
import 'package:news_reader/ui/home.dart' show pickOpml;

import 'support/fake.dart';

void main() {
  const url = 'https://example.com/feed';

  testWidgets('first run: follow a feed, sort a post, undo – all by buttons', (tester) async {
    final r = memoryReader(FakeCollector({url: feedResponse('Example', 2)}));
    final i = (await tester.runAsync(() => I18n.load('en')))!;
    await tester.pumpWidget(NewsApp(reader: r, i18n: i));
    await tester.pumpAndSettle();

    expect(find.text('Your front page is empty.'), findsOneWidget);
    await tester.tap(find.text('Add your first feed'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'example.com/feed');
    await tester.tap(find.widgetWithText(FilledButton, 'Follow'));
    await tester.pumpAndSettle();
    expect(find.text('Now following Example – 2 posts found.'), findsOneWidget);
    expect(find.byTooltip('Unfollow: Example'), findsOneWidget);

    await tester.tap(find.text('Inbox').last);
    await tester.pumpAndSettle();
    expect(find.text('Post 0'), findsOneWidget);
    expect(find.text('2 new posts – read now, later or not interested?'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, 'Later').first);
    await tester.pumpAndSettle();
    expect(find.text('Post 0'), findsNothing);
    expect(find.text('Saved for later'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Post 0'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('every view renders in every language', (tester) async {
    final r = memoryReader(FakeCollector({}));
    for (final l in languages) {
      final i = (await tester.runAsync(() => I18n.load(l)))!;
      await tester.pumpWidget(NewsApp(key: ValueKey(l), reader: r, i18n: i));
      await tester.pumpAndSettle();
      for (var n = 0; n < 5; n++) {
        await tester.tap(find.byType(NavigationDestination).at(n));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$l view $n');
      }
    }
  });

  testWidgets('Import OPML in Feeds adds the feeds and reports the result', (tester) async {
    final r = memoryReader(FakeCollector({url: feedResponse('Example', 2)}));
    final i = (await tester.runAsync(() => I18n.load('en')))!;
    var file = '<opml><body><outline text="News"><outline xmlUrl="$url" text="Mine"/></outline>'
        '<outline xmlUrl="https://gone.example/" text="Gone"/></body></opml>';
    pickOpml = () async => file;
    await tester.pumpWidget(NewsApp(reader: r, i18n: i));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(NavigationDestination).at(3));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Import OPML'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 feeds imported.'), findsOneWidget);
    expect(find.textContaining('https://gone.example/: '), findsOneWidget);
    expect(find.byTooltip('Unfollow: Mine'), findsOneWidget);
    expect(r.feeds.values.single.data['g'], 'News');

    await tester.tap(find.text('Import OPML'));
    await tester.pumpAndSettle();
    // INFO: the followed feed is skipped, only the failed one is tried again
    expect(find.text('0 of 1 feed imported.'), findsOneWidget);

    file = 'no opml';
    await tester.tap(find.text('Import OPML'));
    await tester.pumpAndSettle();
    expect(find.text('That’s not an OPML file.'), findsOneWidget);
  });
}
