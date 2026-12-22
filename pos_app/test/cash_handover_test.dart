import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';
import 'package:pos_offline/screens/screens.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/caja.dart';
import 'support/screens.dart';

final _db = DatabaseService();

Future<CashSession> _close(String id, CashHandover? handover, {double coins = 5}) => _db.closeCashSession(
    id: id,
    countedBills: const {100: 3, 50: 1},
    countedCoins: coins,
    closedAt: DateTime.now(),
    closedBy: 'ana',
    handover: handover);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await _db.openForTesting(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
  });

  test('the handover is stored and leaves the rest in the drawer, without changing the result', () async {
    final session = await openTestCaja(bills: {100: 3, 50: 1}, coins: 5);
    await _close(session.id, const CashHandover(recipient: 'Luis', bills: {100: 2}, coins: 1.5));

    final closed = (await _db.getClosedCashSessions()).single;
    expect(closed.difference, 0);
    expect(closed.countedTotal, 355);
    expect(closed.handover!.recipient, 'Luis');
    expect(closed.handover!.total, 201.5);
    expect(closed.remainingBills, {100: 1, 50: 1});
    expect(closed.remainingCoins, 3.5);
    expect(closed.remainingTotal, 153.5);
  });

  test('without a handover everything stays', () async {
    final session = await openTestCaja(bills: {100: 3, 50: 1}, coins: 5);
    await _close(session.id, null);
    final closed = (await _db.getClosedCashSessions()).single;
    expect(closed.handover, isNull);
    expect(closed.remainingTotal, 355);
  });

  test('an impossible handover is refused and the caja stays open', () async {
    final session = await openTestCaja(bills: {100: 3, 50: 1}, coins: 5);
    for (final handover in const [
      CashHandover(recipient: 'Luis', bills: {100: 4}),
      CashHandover(recipient: 'Luis', bills: {20: 1}),
      CashHandover(recipient: 'Luis', bills: {100: -1}),
      CashHandover(recipient: 'Luis', coins: 5.01),
      CashHandover(recipient: 'Luis'),
      CashHandover(recipient: '  ', bills: {100: 1}),
    ]) {
      await expectLater(_close(session.id, handover), throwsA(isA<CashSessionException>()));
    }
    expect(await _db.getOpenCashSession(), isNotNull);
  });

  test('migration from v7 keeps the closings, whose cash all stayed', () async {
    final dir = await Directory.systemTemp.createTemp('pos_caja_v7');
    final path = p.join(dir.path, 'pos.db');
    try {
      await _db.openForTesting(databaseFactoryFfi, path);
      final session = await openTestCaja(bills: {100: 3, 50: 1}, coins: 5);
      await _close(session.id, null);
      // Back to the v7 layout.
      final db = await _db.database;
      for (final column in ['handover_to', 'handover_bills', 'handover_coins']) {
        await db.execute('ALTER TABLE cash_sessions DROP COLUMN $column');
      }
      await db.setVersion(7);

      await _db.openForTesting(databaseFactoryFfi, path);
      expect(await (await _db.database).getVersion(), DatabaseService.schemaVersion);
      final closed = (await _db.getClosedCashSessions()).single;
      expect(closed.handover, isNull);
      expect(closed.remainingTotal, 355);
    } finally {
      await _db.openForTesting(databaseFactoryFfi, inMemoryDatabasePath);
      await dir.delete(recursive: true);
    }
  });

  testWidgets('hands over cash at closing and proposes the rest as the next opening', (tester) async {
    await tester.runAsync(() => openTestCaja(bills: {100: 2, 50: 1}, coins: 5));
    await pumpWithProviders(tester, const CashSessionScreen());
    await tapKey(tester, 'caja-close-start');
    await tapKey(tester, 'close-100-plus');
    await tapKey(tester, 'close-100-plus');
    await tapKey(tester, 'close-50-plus');
    await typeKey(tester, 'caja-close-coins', '5');
    expect(isEnabled(tester, 'caja-close-confirm'), isTrue);

    // Optional, but complete when used.
    await tapKey(tester, 'handover-switch');
    expect(isEnabled(tester, 'caja-close-confirm'), isFalse);
    expect(find.byKey(const Key('handover-20-plus')), findsNothing);
    await tapKey(tester, 'handover-all');
    expect(textOf(tester, 'handover-total'), '\$255.00');
    expect(textOf(tester, 'handover-problem'), 'Escriba quién recibe el dinero.');
    await typeKey(tester, 'handover-recipient-input', 'Luis');
    expect(textOf(tester, 'handover-remaining'), '\$0.00');
    await tapKey(tester, 'handover-50-plus');
    expect(textOf(tester, 'handover-problem'), contains('más billetes de \$50'));
    expect(isEnabled(tester, 'caja-close-confirm'), isFalse);
    await tapKey(tester, 'handover-50-minus');
    await tapKey(tester, 'handover-50-minus');
    await typeKey(tester, 'handover-coins', '');
    expect(textOf(tester, 'handover-remaining'), '\$55.00');
    expect(textOf(tester, 'caja-result'), 'Cuadra');

    await tapKey(tester, 'caja-close-confirm');
    expect(find.textContaining('Se entrega a Luis: \$200.00'), findsOneWidget);
    await tapKey(tester, 'caja-close-accept');
    expect(textOf(tester, 'handover-recipient'), 'Recibió: Luis');
    expect(textOf(tester, 'handover-remaining'), '\$55.00');

    // The next opening starts with what was left, and can be corrected.
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(textOf(tester, 'caja-carried'), '\$55.00');
    expect(textOf(tester, 'caja-open-total'), '\$55.00');
    expect(find.byKey(const Key('caja-carried-difference')), findsNothing);
    await tapKey(tester, 'open-50-minus');
    expect(textOf(tester, 'caja-carried-difference'), contains('\$50.00 menos'));
    await tapKey(tester, 'open-50-plus');
    await tapKey(tester, 'caja-open-confirm');
    await tapKey(tester, 'caja-open-accept');
    expect(textOf(tester, 'caja-opening-total'), '\$55.00');

    await tapKey(tester, 'caja-history');
    expect(find.text('Entregado \$200.00 a Luis'), findsOneWidget);
  });
}
