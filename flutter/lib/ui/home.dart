import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/collector.dart';
import '../core/feed_id.dart';
import '../core/opml.dart';
import '../core/reader.dart';
import '../core/records.dart';
import '../i18n.dart';
import '../main.dart' show version;

// INFO: views in the PWA's order – Inbox, Later, Done, Feeds, Settings (nav and keys 1–5 there)
const views = ['inbox', 'later', 'done', 'feeds', 'settings'];
const langNames = {'en': 'English', 'de': 'Deutsch', 'fr': 'Français', 'it': 'Italiano', 'es': 'Español'};

// INFO: = ERRC in app/js/app.js – server error codes → errc.* texts
const errc = {
  'NO_FEED_DETECTED': 'no_feed', 'PLATFORM_NO_FEED': 'platform', 'DNS_FAILED': 'dns', 'UPSTREAM_FETCH_FAILED': 'upstream',
  'UPSTREAM_HTTP_ERROR': 'upstream', 'UPSTREAM_TOO_LARGE': 'too_large', 'TOO_MANY_REDIRECTS': 'redirects', 'INVALID_URL': 'invalid',
  'UNSUPPORTED_URL': 'invalid', 'FORBIDDEN_HOST': 'invalid', 'RATE_LIMITED': 'busy', 'BUSY': 'busy', 'HTTP_502': 'down',
  'HTTP_503': 'down', 'HTTP_504': 'down',
};

String errText(I18n i, Object e) {
  if (e is ReaderError) return i.t(e.key);
  if (e is! CollectorError) return i.t('errc.generic');
  if (e.code == 'UPSTREAM_HTTP_ERROR' && (e.status == 401 || e.status == 403)) return i.t('errc.blocked');
  if (errc[e.code] != null) return i.t('errc.${errc[e.code]}');
  if (e.code == 'TIMEOUT') return i.t('err.timeout');
  if (e.code == 'UNREACHABLE') return i.t('err.unreachable');
  return i.t('errc.generic');
}

class Home extends StatefulWidget {
  const Home({super.key, required this.reader, required this.i18n, required this.onLanguage, required this.onTheme});

  final Reader reader;
  final I18n i18n;
  final Future<void> Function(String) onLanguage;
  final VoidCallback onTheme;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  int index = 0;
  bool refreshing = false;

  Reader get r => widget.reader;
  I18n get i => widget.i18n;

  @override
  void initState() {
    super.initState();
    r.listen(() {
      if (mounted) setState(() {});
    });
    WidgetsBinding.instance.addObserver(this);
    if (r.liveFeeds.isNotEmpty) _refresh(quiet: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // INFO: refresh on open, like the PWA – at most every 15 minutes (the Collector's refresh window)
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final last = (r.kv['lastRefresh'] as num?)?.toInt() ?? 0;
    if (state == AppLifecycleState.resumed && DateTime.now().millisecondsSinceEpoch - last > 15 * 60 * 1000) _refresh(quiet: true);
  }

  Future<void> _refresh({bool quiet = false, bool force = false}) async {
    if (refreshing) return;
    setState(() => refreshing = true);
    final failed = await r.refresh(force: force);
    if (!mounted) return;
    setState(() => refreshing = false);
    if (failed > 0 && !quiet) _toast(i.t('toast.refresh_failed', {'n': failed}));
  }

  void _toast(String text, {VoidCallback? undo}) {
    final m = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    m.showSnackBar(SnackBar(
      content: Text(text),
      // INFO: like the PWA toast – undo stays possible for a few seconds, then the toast goes
      persist: false,
      duration: const Duration(seconds: 6),
      action: undo == null ? null : SnackBarAction(label: i.t('toast.undo'), onPressed: undo),
    ));
  }

  Future<void> _open(String url) async {
    final u = httpUrl(url);
    if (u.isNotEmpty) await launchUrl(Uri.parse(u), mode: LaunchMode.externalApplication);
  }

  Future<void> _move(Post p, String s) async {
    // INFO: "Read now" opens the post and moves it to Done – like a click on its headline
    if (s == 'open') return _open(p.url);
    final target = s == 'reading' ? 'done' : s;
    if (s == 'reading') await _open(p.url);
    if (target == r.stateOf(p.id) && s == 'reading') return;
    final before = await r.setState([p.id], target);
    if (!mounted) return;
    _toast(i.t('toast.$target'), undo: () => r.restore([p.id], before));
  }

  @override
  Widget build(BuildContext context) {
    final inboxCount = r.inbox().length;
    final view = views[index];
    final dest = [
      (Icons.inbox_outlined, Icons.inbox, 'nav.inbox'),
      (Icons.bookmark_outline, Icons.bookmark, 'nav.later'),
      (Icons.check_circle_outline, Icons.check_circle, 'nav.done'),
      (Icons.rss_feed_outlined, Icons.rss_feed, 'nav.feeds'),
      (Icons.settings_outlined, Icons.settings, 'app.settings'),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(i.t(dest[index].$3)),
        actions: [
          if (view == 'inbox' && r.liveFeeds.isNotEmpty)
            IconButton(
              tooltip: i.t('inbox.check'),
              onPressed: refreshing ? null : () => _refresh(force: true),
              icon: refreshing ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SafeArea(
        child: switch (view) {
          'feeds' => FeedsView(reader: r, i18n: i),
          'settings' => SettingsView(reader: r, i18n: i, onLanguage: widget.onLanguage, onTheme: widget.onTheme, open: _open),
          _ => PostList(view: view, reader: r, i18n: i, onMove: _move, onRefresh: () => _refresh(force: true), onAddFeed: () => setState(() => index = 3)),
        },
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (n) => setState(() => index = n),
        destinations: [
          for (var n = 0; n < dest.length; n++)
            NavigationDestination(
              icon: n == 0 && inboxCount > 0 ? Badge(label: Text('$inboxCount'), child: Icon(dest[n].$1)) : Icon(dest[n].$1),
              selectedIcon: Icon(dest[n].$2),
              label: i.t(dest[n].$3),
            ),
        ],
      ),
    );
  }
}

// ── Inbox, Later, Done ─────────────────────────────────────────────────────

// INFO: = ACTIONS in app/js/app.js – [state, label] per view; swipes are a shortcut, every action is a button too
const actions = {
  'inbox': [('reading', 'act.reading'), ('later', 'act.later'), ('dismissed', 'act.dismissed')],
  'later': [('reading', 'act.reading'), ('done', 'act.done'), ('dismissed', 'act.remove')],
  'done': [('reading', 'act.again'), ('later', 'act.later')],
  'dismissed': [('new', 'act.restore')],
};

class PostList extends StatefulWidget {
  const PostList({super.key, required this.view, required this.reader, required this.i18n, required this.onMove, required this.onRefresh, required this.onAddFeed});

  final String view;
  final Reader reader;
  final I18n i18n;
  final Future<void> Function(Post, String) onMove;
  final Future<void> Function() onRefresh;
  final VoidCallback onAddFeed;

  @override
  State<PostList> createState() => _PostListState();
}

class _PostListState extends State<PostList> {
  bool showDismissed = false;

  @override
  Widget build(BuildContext context) {
    final i = widget.i18n, r = widget.reader;
    final view = widget.view == 'done' && showDismissed ? 'dismissed' : widget.view;
    final posts = view == 'inbox' ? r.inbox() : r.itemsIn(view);
    final header = <Widget>[
      if (view == 'inbox' && posts.isNotEmpty) _Intro(i.t('inbox.count', {'n': posts.length})),
      if (view == 'later') _Intro(i.t('views.later.text')),
      if (view == 'done' || view == 'dismissed')
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(children: [
            Expanded(child: Text(i.t('views.$view.text'), style: Theme.of(context).textTheme.bodyMedium)),
            TextButton.icon(
              onPressed: () => setState(() => showDismissed = !showDismissed),
              icon: Icon(showDismissed ? Icons.arrow_back : Icons.block),
              label: Text(i.t(showDismissed ? 'nav.done' : 'views.done.show_dismissed')),
            ),
          ]),
        ),
    ];
    Widget list;
    if (posts.isEmpty) {
      list = ListView(children: [...header, _Empty(view: view, reader: r, i18n: i, onAddFeed: widget.onAddFeed)]);
    } else {
      list = ListView.builder(
        itemCount: header.length + posts.length,
        itemBuilder: (context, n) {
          if (n < header.length) return header[n];
          final p = posts[n - header.length];
          final tile = PostTile(post: p, feed: r.feedTitle(p.feedId), actions: actions[view]!, i18n: i, onMove: widget.onMove);
          if (view != 'inbox') return tile;
          // INFO: swipe right → Later, left → Not interested (SWIPE_DEFAULT in the PWA)
          return Dismissible(
            key: ValueKey(p.id),
            background: _SwipeBg(Icons.bookmark, i.t('act.later'), Alignment.centerLeft),
            secondaryBackground: _SwipeBg(Icons.close, i.t('act.dismissed'), Alignment.centerRight),
            onDismissed: (d) => widget.onMove(p, d == DismissDirection.startToEnd ? 'later' : 'dismissed'),
            child: tile,
          );
        },
      );
    }
    return view == 'inbox' && r.liveFeeds.isNotEmpty ? RefreshIndicator(onRefresh: widget.onRefresh, child: list) : list;
  }
}

class _Intro extends StatelessWidget {
  const _Intro(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(text, style: Theme.of(context).textTheme.bodyMedium));
}

class _SwipeBg extends StatelessWidget {
  const _SwipeBg(this.icon, this.label, this.align);

  final IconData icon;
  final String label;
  final Alignment align;

  @override
  Widget build(BuildContext context) => Container(
        color: Theme.of(context).colorScheme.secondaryContainer,
        alignment: align,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(icon), const SizedBox(width: 8), Text(label)]),
      );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.view, required this.reader, required this.i18n, required this.onAddFeed});

  final String view;
  final Reader reader;
  final I18n i18n;
  final VoidCallback onAddFeed;

  @override
  Widget build(BuildContext context) {
    final i = i18n, text = Theme.of(context).textTheme;
    final noFeeds = view == 'inbox' && reader.liveFeeds.isEmpty;
    final title = noFeeds ? i.t('inbox.empty_title') : view == 'inbox' ? i.t('inbox.zero') : i.t('views.$view.empty');
    final hint = noFeeds ? i.t('inbox.empty_text') : view == 'inbox' ? '' : i.t('views.$view.hint');
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(children: [
        Text(title, style: text.titleLarge, textAlign: TextAlign.center),
        if (hint.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(hint, textAlign: TextAlign.center)),
        if (noFeeds)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: FilledButton.icon(onPressed: onAddFeed, icon: const Icon(Icons.add), label: Text(i.t('inbox.add_first'))),
          ),
      ]),
    );
  }
}

class PostTile extends StatelessWidget {
  const PostTile({super.key, required this.post, required this.feed, required this.actions, required this.i18n, required this.onMove});

  final Post post;
  final String feed;
  final List<(String, String)> actions;
  final I18n i18n;
  final Future<void> Function(Post, String) onMove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date = post.time > 0 ? MaterialLocalizations.of(context).formatShortMonthDay(DateTime.fromMillisecondsSinceEpoch(post.time)) : '';
    final meta = [if (feed.isNotEmpty) feed, if (date.isNotEmpty) date].join(' · ');
    final summary = I18n.plain(post.summary).trim();
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (meta.isNotEmpty) Text(meta, style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          // INFO: the headline opens the post, like "Read now"
          InkWell(
            onTap: () => onMove(post, actions.first.$1 == 'new' ? 'open' : 'reading'),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(post.title, style: theme.textTheme.titleMedium),
            ),
          ),
          if (summary.isNotEmpty) Text(summary, maxLines: 3, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium),
          Wrap(spacing: 4, children: [
            for (final (s, label) in actions)
              s == actions.first.$1
                  ? FilledButton.tonal(onPressed: () => onMove(post, s), child: Text(i18n.t(label)))
                  : TextButton(onPressed: () => onMove(post, s), child: Text(i18n.t(label))),
          ]),
        ]),
      ),
    );
  }
}

// ── Feeds ──────────────────────────────────────────────────────────────────

class FeedsView extends StatefulWidget {
  const FeedsView({super.key, required this.reader, required this.i18n});

  final Reader reader;
  final I18n i18n;

  @override
  State<FeedsView> createState() => _FeedsViewState();
}

/// Lets the user pick an OPML file; null when cancelled. Replaced in widget tests.
Future<String?> Function() pickOpml = () async {
  // INFO: no type filter – OPML has no common MIME type or UTI, the parser decides
  final f = await openFile();
  if (f == null) return null;
  if (await f.length() > maxOpmlBytes) return '';
  return utf8.decode(await f.readAsBytes(), allowMalformed: true);
};

class _FeedsViewState extends State<FeedsView> {
  final url = TextEditingController();
  bool busy = false;
  String? error, done;
  String? importText, importError;

  @override
  void dispose() {
    url.dispose();
    super.dispose();
  }

  Future<void> _follow() async {
    setState(() {
      busy = true;
      error = done = null;
    });
    try {
      final res = await widget.reader.follow(url.text);
      url.clear();
      done = widget.i18n.t('feeds.following', {'n': res.count, 'title': res.title});
    } catch (e) {
      error = errText(widget.i18n, e);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _import() async {
    final i = widget.i18n;
    final text = await pickOpml();
    if (text == null || !mounted) return;
    List<OpmlFeed> list;
    try {
      list = parseOpml(text);
    } on FormatException {
      setState(() {
        importText = null;
        importError = i.t('feeds.import_invalid');
      });
      return;
    }
    setState(() {
      busy = true;
      importError = null;
      importText = i.t('feeds.importing', {'n': list.length});
    });
    final res = await widget.reader.importOpml(list, progress: (d, n) {
      if (mounted) setState(() => importText = i.t('feeds.importing_progress', {'done': d, 'n': n}));
    });
    if (!mounted) return;
    setState(() {
      busy = false;
      importText = res.todo == 0
          ? i.t('feeds.import_nothing', {'n': res.found})
          : i.t('feeds.imported', {'ok': res.todo - res.failed.length, 'n': res.todo});
      importError = res.failed.isEmpty ? null : [for (final e in res.failed.entries) '${e.key}: ${errText(i, e.value)}'].join('\n');
    });
  }

  Future<void> _unfollow(Rec f) async {
    final i = widget.i18n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(i.t('feeds.unfollow_title')),
        content: Text(i.t('feeds.unfollow_body', {'title': widget.reader.feedTitle(f.id)})),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(i.t('dlg.cancel'))),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(i.t('feeds.unfollow'))),
        ],
      ),
    );
    if (ok == true) await widget.reader.unfollow(f.id);
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.i18n, r = widget.reader, text = Theme.of(context).textTheme;
    final feeds = r.liveFeeds;
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(i.t('feeds.follow_title'), style: text.titleMedium),
      Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(i.t('feeds.follow_text'))),
      TextField(
        controller: url,
        enabled: !busy,
        keyboardType: TextInputType.url,
        autocorrect: false,
        textInputAction: TextInputAction.go,
        onSubmitted: (_) => _follow(),
        decoration: InputDecoration(labelText: i.t('feeds.url_label'), errorText: error, helperText: busy ? i.t('feeds.asking') : done),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Align(alignment: Alignment.centerLeft, child: FilledButton(onPressed: busy ? null : _follow, child: Text(i.t('feeds.follow')))),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(onPressed: busy ? null : _import, icon: const Icon(Icons.upload_file), label: Text(i.t('feeds.import'))),
        ),
      ),
      if (importText != null) Padding(padding: const EdgeInsets.only(top: 8), child: Semantics(liveRegion: true, child: Text(importText!))),
      if (importError != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(liveRegion: true, child: Text(importError!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ),
      const SizedBox(height: 24),
      Text(feeds.isEmpty ? i.t('feeds.none') : i.t('feeds.count', {'n': feeds.length}), style: text.titleMedium),
      for (final f in feeds)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(r.feedTitle(f.id)),
          subtitle: Text(r.failed[f.id] != null ? errText(i, r.failed[f.id]!) : hostOf(f.str('url'))),
          trailing: IconButton(tooltip: '${i.t('feeds.unfollow')}: ${r.feedTitle(f.id)}', icon: const Icon(Icons.delete_outline), onPressed: () => _unfollow(f)),
        ),
    ]);
  }
}

// ── Settings ───────────────────────────────────────────────────────────────

class SettingsView extends StatefulWidget {
  const SettingsView({super.key, required this.reader, required this.i18n, required this.onLanguage, required this.onTheme, required this.open});

  final Reader reader;
  final I18n i18n;
  final Future<void> Function(String) onLanguage;
  final VoidCallback onTheme;
  final Future<void> Function(String) open;

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  late final server = TextEditingController(text: widget.reader.kv['server'] as String? ?? '');
  String? error;

  @override
  void dispose() {
    server.dispose();
    super.dispose();
  }

  Future<void> _saveServer() async {
    try {
      await widget.reader.setServer(server.text);
      setState(() => error = null);
    } on ReaderError {
      setState(() => error = widget.i18n.t('settings.invalid_url'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.i18n, r = widget.reader, text = Theme.of(context).textTheme;
    final site = '$defaultServer${i.lang == 'en' ? '' : '${i.lang}/'}';
    return ListView(padding: const EdgeInsets.all(16), children: [
      Text(i.t('settings.subtitle', {'version': version})),
      const SizedBox(height: 24),
      Text(i.t('settings.look_title'), style: text.titleMedium),
      const SizedBox(height: 8),
      DropdownMenu<String>(
        label: Text(i.t('settings.language')),
        initialSelection: i.lang,
        onSelected: (l) => l == null ? null : widget.onLanguage(l),
        dropdownMenuEntries: [for (final l in languages) DropdownMenuEntry(value: l, label: langNames[l]!)],
      ),
      const SizedBox(height: 12),
      DropdownMenu<String>(
        label: Text(i.t('settings.theme')),
        initialSelection: (r.kv['theme'] as String?) ?? 'auto',
        onSelected: (v) async {
          await r.setKv('theme', v);
          widget.onTheme();
        },
        dropdownMenuEntries: [for (final v in ['auto', 'light', 'dark']) DropdownMenuEntry(value: v, label: i.t('settings.theme_$v'))],
      ),
      const SizedBox(height: 24),
      Text(i.t('settings.server_title'), style: text.titleMedium),
      Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(i.t('settings.server_text'))),
      TextField(
        controller: server,
        keyboardType: TextInputType.url,
        autocorrect: false,
        onSubmitted: (_) => _saveServer(),
        decoration: InputDecoration(labelText: i.t('settings.server_label'), hintText: defaultServer, errorText: error),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Align(alignment: Alignment.centerLeft, child: OutlinedButton(onPressed: _saveServer, child: Text(i.t('settings.save')))),
      ),
      const SizedBox(height: 24),
      Wrap(spacing: 8, children: [
        TextButton(onPressed: () => widget.open('${site}privacy.html'), child: Text(i.t('settings.privacy'))),
        TextButton(onPressed: () => widget.open('${site}imprint.html'), child: Text(i.t('settings.imprint'))),
        TextButton(onPressed: () => widget.open('https://kreativ-anders.de'), child: Text(i.t('settings.by'))),
      ]),
    ]);
  }
}
