import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// INFO: the Dart twin of tests/support/gherkin.mjs – runs a feature of ../gherkin/executable/ against Dart step
//       definitions, so PWA and native app share one spec. Supports Background, Rule, Scenario, Scenario Outline + Examples.
//       Every step needs exactly one definition, and every definition must be used.

class Steps {
  final _defs = <(RegExp, void Function(List<String>))>[];
  final _used = <RegExp>{};

  /// {string} = "…", {int} = an integer – like Cucumber expressions in tests/support/gherkin.mjs
  void step(String pattern, void Function(List<String> args) fn) {
    final re = RegExp('^${RegExp.escape(pattern).replaceAll(r'\{string\}', '"([^"]*)"').replaceAll(r'\{int\}', r'(-?\d+)')}\$');
    _defs.add((re, fn));
  }

  /// A regular expression step, for the features whose JS twin uses one.
  void re(String pattern, void Function(List<String> args) fn) => _defs.add((RegExp(pattern), fn));

  void run(String featurePath) {
    final scenarios = _parse(File(featurePath).readAsLinesSync());
    group(featurePath.split('/').last, () {
      for (final (name, steps) in scenarios) {
        test(name, () {
          for (final s in steps) {
            final hits = [for (final d in _defs) if (d.$1.hasMatch(s)) d];
            expect(hits.length, 1, reason: 'step "$s" needs exactly one definition');
            _used.add(hits.single.$1);
            final m = hits.single.$1.firstMatch(s)!;
            hits.single.$2([for (var g = 1; g <= m.groupCount; g++) m.group(g) ?? '']);
          }
        });
      }
      test('every step definition is used', () {
        expect([for (final d in _defs) if (!_used.contains(d.$1)) d.$1.pattern], isEmpty);
      });
    });
  }

  static final _kw = RegExp(r'^(Given|When|Then|And|But) (.+)$');

  List<(String, List<String>)> _parse(List<String> lines) {
    final out = <(String, List<String>)>[];
    String? name;
    var steps = <String>[];
    List<String>? header;
    var outline = false;
    // INFO: Background steps run before every scenario of the feature
    final background = <String>[];
    var inBackground = false;

    void flush() {
      if (name != null && !outline) out.add((name, [...background, ...steps]));
    }

    for (final raw in lines) {
      final l = raw.trim();
      if (l.startsWith('Background:')) {
        inBackground = true;
      } else if (inBackground && _kw.hasMatch(l)) {
        background.add(_kw.firstMatch(l)!.group(2)!);
      } else if (l.startsWith('Scenario Outline:') || l.startsWith('Scenario:')) {
        inBackground = false;
        flush();
        outline = l.startsWith('Scenario Outline:');
        name = l.substring(l.indexOf(':') + 1).trim();
        steps = [];
        header = null;
      } else if (l.startsWith('Rule:') || l.startsWith('Feature:')) {
        flush();
        name = null;
        inBackground = false;
      } else if (_kw.hasMatch(l) && name != null) {
        steps.add(_kw.firstMatch(l)!.group(2)!);
      } else if (l.startsWith('|') && outline && name != null) {
        final cells = l.substring(1, l.length - 1).split('|').map((c) => c.trim()).toList();
        if (header == null) {
          header = cells;
          continue;
        }
        final h = header;
        String fill(String s) {
          for (var c = 0; c < h.length; c++) {
            s = s.replaceAll('<${h[c]}>', cells[c]);
          }
          return s;
        }

        out.add(('$name (${cells.join(', ')})', [...background, for (final s in steps) fill(s)]));
      }
    }
    flush();
    return out;
  }
}
