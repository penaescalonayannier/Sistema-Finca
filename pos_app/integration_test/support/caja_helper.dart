import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Opening balance of the suites: enough of every small bill, so the change
/// dialog suggests the usual breakdown and it is recorded.
const Map<int, int> defaultOpeningBills = {5: 10, 10: 10, 20: 10, 50: 10, 100: 5};

Future<void> _waitFor(WidgetTester tester, Finder finder, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 15));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) {
      await tester.pump(const Duration(milliseconds: 400)); // route animation
      return;
    }
  }
  throw TestFailure('Not found: $what');
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(Key(key));
  await _waitFor(tester, finder, key);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 400));
}

/// Types the count of each bill in a grid (`open` or `close`).
Future<void> countBills(WidgetTester tester, String prefix, Map<int, int> bills) async {
  for (final entry in bills.entries) {
    await tapKey(tester, '$prefix-${entry.key}-count');
    final input = find.byKey(const Key('bill-count-input'));
    await _waitFor(tester, input, 'count dialog');
    await tester.enterText(input, '${entry.value}');
    await tester.tap(find.text('Aceptar'));
    await tester.pump(const Duration(milliseconds: 500));
  }
}

/// From the home screen: opens today's caja and returns to the home screen.
/// Products are not shown until this is done. A downloaded catalog is not
/// needed: without it the opening inventory waits for the first download.
Future<void> openCaja(
  WidgetTester tester, {
  Map<int, int> bills = defaultOpeningBills,
  String coins = '100',
}) async {
  await tapKey(tester, 'caja-status');
  await _waitFor(tester, find.byKey(const Key('caja-open-confirm')), 'opening form');
  await countBills(tester, 'open', bills);
  await tester.enterText(find.byKey(const Key('caja-open-coins')), coins);
  await tester.pump(const Duration(milliseconds: 300));
  await tapKey(tester, 'caja-open-confirm');
  await tapKey(tester, 'caja-open-accept');
  await _waitFor(tester, find.byKey(const Key('caja-close-start')), 'open caja');
  await tester.tap(find.byType(BackButton));
  await _waitFor(tester, find.textContaining('Caja abierta'), 'home with the caja open');
  await tester.pump(const Duration(milliseconds: 600));
}
