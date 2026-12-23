// Gherkin: gherkin/mobile_app.feature
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

  // INFO: the stores refuse icons in the wrong size, and App Store icons with transparency
  test('the app icons are the News mark in every size, without the Flutter default', () {
    const dir = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    final images = (jsonDecode(read('$dir/Contents.json')) as Map<String, Object?>)['images']! as List<Object?>;
    for (final im in images.cast<Map<String, Object?>>()) {
      final bytes = File('$dir/${im['filename']}').readAsBytesSync();
      final px = (double.parse((im['size'] as String).split('x').first) * int.parse((im['scale'] as String)[0])).round();
      final head = ByteData.sublistView(bytes, 16, 24);
      expect([head.getUint32(0), head.getUint32(4)], [px, px], reason: im['filename'] as String);
      expect(bytes[25], 2, reason: '${im['filename']} must be RGB without alpha');
    }
    // INFO: the dark ground of app/icons/news.svg, not the white of Flutter's default icon. The first pixel of a PNG
    //       is stored unfiltered whatever the row filter, so it can be read from the inflated IDAT data directly
    final png = File('$dir/Icon-App-1024x1024@1x.png').readAsBytesSync();
    final idat = BytesBuilder();
    for (var o = 8; o < png.length;) {
      final len = ByteData.sublistView(png, o, o + 4).getUint32(0);
      if (String.fromCharCodes(png.sublist(o + 4, o + 8)) == 'IDAT') idat.add(png.sublist(o + 8, o + 8 + len));
      o += 12 + len;
    }
    expect(zlib.decode(idat.takeBytes()).sublist(1, 4), [0x29, 0x29, 0x29]);
    final adaptive = read('android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml');
    expect(adaptive, contains('@drawable/ic_launcher_foreground'));
    expect(read('android/app/src/main/res/values/ic_launcher_background.xml'), contains('#292929'));
    expect(RegExp('<path ').allMatches(read('android/app/src/main/res/drawable/ic_launcher_foreground.xml')).length, 4);
    for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(File('android/app/src/main/res/mipmap-$d/ic_launcher.png').existsSync(), isTrue, reason: d);
    }
  });
}
