import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'core/collector.dart';
import 'core/reader.dart';
import 'core/store.dart';
import 'i18n.dart';
import 'ui/home.dart';

const version = '0.1.0';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final reader = Reader(Store(await getApplicationSupportDirectory()), Collector());
  await reader.load();
  runApp(NewsApp(reader: reader));
}

// INFO: colours of app/theme.css – one accent (--brand) as a surface, graphite and white as the base
const brand = Color(0xFFFFA500);

ThemeData _theme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: brand,
    brightness: b,
    primary: dark ? brand : const Color(0xFF8A5300),
    onPrimary: dark ? Colors.black : Colors.white,
    surface: dark ? const Color(0xFF292929) : Colors.white,
  );
  return ThemeData(colorScheme: scheme, useMaterial3: true);
}

class NewsApp extends StatefulWidget {
  const NewsApp({super.key, required this.reader, this.i18n});

  final Reader reader;
  final I18n? i18n;

  @override
  State<NewsApp> createState() => _NewsAppState();
}

class _NewsAppState extends State<NewsApp> {
  I18n? i18n;

  @override
  void initState() {
    super.initState();
    i18n = widget.i18n;
    if (i18n == null) _setLang(widget.reader.kv['lang'] as String?);
  }

  Future<void> _setLang(String? lang) async {
    final l = lang ?? I18n.pick([for (final loc in PlatformDispatcher.instance.locales) loc.languageCode]);
    final next = await I18n.load(l);
    if (mounted) setState(() => i18n = next);
  }

  ThemeMode get _mode => switch (widget.reader.kv['theme']) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system };

  @override
  Widget build(BuildContext context) {
    final t = i18n;
    return MaterialApp(
      title: 'News',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: _mode,
      locale: t == null ? null : Locale(t.lang),
      supportedLocales: [for (final l in languages) Locale(l)],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: t == null
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : Home(
              reader: widget.reader,
              i18n: t,
              onLanguage: (l) async {
                await widget.reader.setKv('lang', l);
                await _setLang(l);
              },
              onTheme: () => setState(() {}),
            ),
    );
  }
}
