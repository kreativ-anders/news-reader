// Gherkin: gherkin/mobile_app.feature
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// INFO: the store setup is spread over fastlane, Xcode, Gradle and two workflows – these checks keep them in step
void main() {
  String read(String path) => File(path).readAsStringSync();
  String one(String text, String pattern) => RegExp(pattern, multiLine: true).firstMatch(text)!.group(1)!;

  test('fastlane uploads the app ids that Xcode and Gradle build', () {
    final appfile = read('fastlane/Appfile');
    final ios = one(appfile, r'app_identifier "([^"]+)"');
    final android = one(appfile, r'package_name "([^"]+)"');
    final xcode = RegExp(r'PRODUCT_BUNDLE_IDENTIFIER = ([^;]+);').allMatches(read('ios/Runner.xcodeproj/project.pbxproj')).map((m) => m[1]!).toSet();
    expect(xcode, containsAll([ios, '$ios.RunnerTests']));
    expect(one(read('android/app/build.gradle.kts'), r'applicationId = "([^"]+)"'), android);
  });

  test('store uploads run only for mobile tags, read only, with secrets from their environment', () {
    final wf = read('../.github/workflows/mobile-store.yml');
    expect(RegExp(r"if: startsWith\(github\.ref, 'refs/tags/mobile-v'\)").allMatches(wf).length, 2);
    expect(RegExp(r'environment: app-stores').allMatches(wf).length, 2);
    expect(wf, contains('permissions:\n  contents: read'));
    expect(wf, isNot(contains('pull_request')));
    expect(RegExp(r'persist-credentials: false').allMatches(wf).length, 2);
    // INFO: secrets only through env:, never spliced into a script
    for (final line in wf.split('\n').where((l) => l.contains(r'${{ secrets.'))) {
      expect(line.trim(), matches(RegExp(r'^[A-Z0-9_]+: \$\{\{ secrets\.[A-Z0-9_]+ \}\}$')), reason: line);
    }
  });

  test('the release starts the store uploads, and fastlane keeps quiet and leaves the version alone', () {
    expect(read('../.github/workflows/mobile-release.yml'), contains('gh workflow run mobile-store.yml --ref "mobile-v\$NEXT"'));
    final fastfile = read('fastlane/Fastfile');
    expect(fastfile, contains('opt_out_usage'));
    expect(fastfile, isNot(matches(RegExp(r'increment_|flutter_version|--build-number|--build-name'))));
    expect(read('.flutter-version').trim(), matches(RegExp(r'^\d+\.\d+\.\d+$')));
  });
}
