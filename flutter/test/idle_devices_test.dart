// Gherkin: gherkin/executable/idle_devices.feature
import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/records.dart';
import 'package:news_reader/core/sync_rules.dart';

import 'support/gherkin.dart';

void main() {
  final s = Steps();
  const now = 1800000000000, own = 'own';
  late Rec device;
  Rec make(String id, Map<String, Object?> data) => Rec('device', id, {'name': 'Phone', 'platform': 'Phone', 'pub': 'p', ...data}, now);

  s.re(r'^(another|this) device last active (-?\d+) days ago$', (a) {
    device = make(a[0] == 'this' ? own : 'other', {'since': now - 1000 * day, 'seen': now - int.parse(a[1]) * day});
  });
  s.step('another device paired {int} days ago without last activity', (a) => device = make('other', {'since': now - int.parse(a[0]) * day}));
  s.step('another device without any date', (_) => device = make('other', {}));
  s.re(r'^it is (active|inactive)$', (a) => expect(isIdleDevice(device, own, now), a[0] == 'inactive'));

  s.run('../gherkin/executable/idle_devices.feature');
}
