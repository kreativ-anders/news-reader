// Gherkin: gherkin/mobile_app.feature
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/main.dart';

void main() {
  // INFO: .github/workflows/mobile-release.yml bumps both; the build number after "+" only goes to the stores
  test('the version shown in Settings is the one in pubspec.yaml', () {
    final m = RegExp(r'^version: (\d+\.\d+\.\d+)\+(\d+)$', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
    expect(m, isNotNull, reason: 'pubspec.yaml needs "version: X.Y.Z+N"');
    expect(version, m!.group(1));
  });
}
