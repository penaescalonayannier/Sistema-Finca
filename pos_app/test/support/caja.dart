import 'package:pos_offline/database/database_service.dart';
import 'package:pos_offline/models/models.dart';

/// Opens the caja so sales can be stored.
Future<CashSession> openTestCaja({DateTime? at, Map<int, int> bills = const {}, double coins = 0}) async {
  final session = CashSession(
      openedAt: at ?? DateTime.now(), openedBy: 'ana', openingBills: bills, openingCoins: coins);
  await DatabaseService().openCashSession(session);
  return session;
}

/// Closes the caja whatever its expected amount is.
Future<CashSession> closeTestCaja(String id) => DatabaseService().closeCashSession(
      id: id,
      countedBills: const {},
      countedCoins: 0,
      closedAt: DateTime.now(),
      closedBy: 'ana',
      notes: 'prueba',
    );
