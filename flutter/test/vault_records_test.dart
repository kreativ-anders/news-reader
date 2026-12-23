// Gherkin: gherkin/executable/vault_records.feature
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:news_reader/core/sync_rules.dart';

import 'support/gherkin.dart';

void main() {
  final s = Steps();
  var now = 0;
  Object? record;
  // INFO: JSON plus the two numbers JSON cannot write
  Object? value(String v) => v == 'NaN' ? double.nan : v == 'Infinity' ? double.infinity : jsonDecode(v);
  Map<String, Object?> rec(String kind, Object? data, [Map<String, Object?> extra = const {}]) =>
      {'kind': kind, 'id': 'r1', 'updatedAt': now, 'data': data, ...extra};

  s.step('it is now {int}', (a) => now = int.parse(a[0]));
  s.re(r'^an? "([^"]+)" record arrives with data (.+?) and "([^"]+)" set to (\S+)$', (a) {
    record = rec(a[0], {...(value(a[1]) as Map), a[2]: value(a[3])});
  });
  s.re(r'^an? "([^"]+)" record arrives with data (?!.* and "[^"]+" set to )(.+)$', (a) => record = rec(a[0], value(a[1])));
  s.re(r'^an "item" record with id (.+) arrives$', (a) {
    record = rec('item', {'s': 'new'}, {'id': a[0] == 'of 201 characters' ? 'x' * 201 : value(a[0])});
  });
  s.re(r'^the value (.+) arrives as a record$', (a) => record = value(a[0]));
  s.re(r'^an item is changed at (.+)$', (a) {
    final at = {'one day from now': now + maxSkewMs, 'one day and 1 ms from now': now + maxSkewMs + 1}[a[0]] ?? value(a[0]);
    record = rec('item', {'s': 'new'}, {'updatedAt': at});
  });
  s.step('the record is accepted', (_) => expect(validRecord(record, now), isTrue, reason: '$record'));
  s.step('the record is dropped', (_) => expect(validRecord(record, now), isFalse, reason: '$record'));

  s.run('../gherkin/executable/vault_records.feature');
}
