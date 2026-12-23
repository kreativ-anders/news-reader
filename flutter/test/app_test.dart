// Gherkin: gherkin/mobile_app.feature
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/i18n.dart';
import 'package:news_reader/main.dart';
import 'package:news_reader/ui/home.dart' show NavBar, pickOpml;
import 'package:news_reader/ui/mark.dart';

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
      for (final key in ['nav.inbox', 'nav.later', 'nav.done', 'nav.feeds']) {
        await tester.tap(find.descendant(of: find.byType(NavBar), matching: find.text(i.t(key))));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$l $key');
      }
      await tester.tap(find.byTooltip(i.t('app.settings')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$l settings');
      await tester.tap(find.text(i.t('nav.sources')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$l sources');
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
    await tester.tap(find.text('Feeds'));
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

  testWidgets('the web app\'s layout: top bar, bottom bar Sources · Inbox · Later · Done · Feeds', (tester) async {
    final r = memoryReader(FakeCollector({url: feedResponse('Example', 2)}));
    final i = (await tester.runAsync(() => I18n.load('en')))!;
    await tester.pumpWidget(NewsApp(reader: r, i18n: i));
    await tester.pumpAndSettle();

    final bar = find.byType(NavBar);
    final labels = tester.widgetList<Text>(find.descendant(of: bar, matching: find.byType(Text))).map((t) => t.data).toList();
    expect(labels, ['Sources', 'Inbox', 'Later', 'Done', 'Feeds']);
    expect(find.byType(DrawerButton), findsNothing, reason: 'Sources opens the drawer, not a menu button');
    // INFO: the web app's logo next to "News" – its headline bar takes the text colour of the appearance
    final mark = tester.widget<NewsMark>(find.byType(NewsMark));
    expect(mark.ink, Theme.of(tester.element(find.byType(NewsMark))).colorScheme.onSurface);
    expect(find.bySemanticsLabel('News – Inbox'), findsOneWidget);
    for (final tip in ['Search and go to', 'Not paired – everything stays on this device', 'Refresh feeds (r)', 'Settings']) {
      expect(find.byTooltip(tip), findsOneWidget, reason: tip);
    }
    expect(find.text('Local only'), findsOneWidget);
    // INFO: up to 420 px wide the sync status is an icon only, like the PWA
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    expect(find.text('Local only'), findsNothing);
    expect(tester.takeException(), isNull);

    bool inboxSelected() => tester.getSemantics(find.descendant(of: bar, matching: find.text('Inbox'))).flagsCollection.isSelected == Tristate.isTrue;
    expect(inboxSelected(), isTrue);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsWidgets);
    expect(inboxSelected(), isFalse, reason: 'Settings is no view of the bottom bar');
  });

  testWidgets('Sources filters the view by folder or feed, the chip leads back to all feeds', (tester) async {
    final r = memoryReader(FakeCollector({
      url: feedResponse('Example', 2),
      'https://other.example/feed': feedResponse('Other', 1, prefix: 'o'),
    }));
    await r.follow(url, folder: 'Tech');
    await r.follow('https://other.example/feed');
    final i = (await tester.runAsync(() => I18n.load('en')))!;
    await tester.pumpWidget(NewsApp(reader: r, i18n: i));
    await tester.pumpAndSettle();
    expect(find.text('Post 0'), findsNWidgets(2));

    await tester.tap(find.text('Sources'));
    await tester.pumpAndSettle();
    expect(find.text('All feeds'), findsOneWidget);
    expect(find.text('Tech'), findsOneWidget);
    await tester.tap(find.text('Other'));
    await tester.pumpAndSettle();
    expect(find.text('Post 0'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Other'), findsOneWidget);

    await tester.tap(find.byTooltip('All feeds'));
    await tester.pumpAndSettle();
    expect(find.text('Post 0'), findsNWidgets(2));

    await tester.tap(find.text('Sources'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tech'));
    await tester.pumpAndSettle();
    expect(find.text('Post 1'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Tech'), findsOneWidget);
  });

  testWidgets('search goes to views, feeds and posts', (tester) async {
    final r = memoryReader(FakeCollector({url: feedResponse('Example', 2)}));
    await r.follow(url);
    await r.setState(['e1'], 'later');
    final i = (await tester.runAsync(() => I18n.load('en')))!;
    await tester.pumpWidget(NewsApp(reader: r, i18n: i));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Search and go to'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'post 1');
    await tester.pumpAndSettle();
    expect(find.text('1 result'), findsOneWidget);
    expect(find.text('Example · Later'), findsOneWidget);
    await tester.tap(find.text('Post 1'));
    await tester.pumpAndSettle();
    expect(find.text(i.t('views.later.text')), findsOneWidget);

    await tester.tap(find.byTooltip('Search and go to'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'feeds');
    await tester.testTextInput.receiveAction(TextInputAction.go);
    await tester.pumpAndSettle();
    expect(find.text('Import OPML'), findsOneWidget);
  });
}
