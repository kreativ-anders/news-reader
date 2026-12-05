import 'dart:io';

// INFO: app/i18n/*.json stays the one source of the app texts; run from flutter/ after changing them:
//       dart run tool/copy_i18n.dart   (test/i18n_test.dart fails while the copies differ)

void main() {
  final src = Directory('../app/i18n');
  final dst = Directory('assets/i18n')..createSync(recursive: true);
  for (final f in src.listSync().whereType<File>().where((f) => f.path.endsWith('.json'))) {
    f.copySync('${dst.path}/${f.uri.pathSegments.last}');
    stdout.writeln('copied ${f.uri.pathSegments.last}');
  }
}
