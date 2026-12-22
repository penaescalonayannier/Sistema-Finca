import 'package:flutter/foundation.dart';

import '../database/database_service.dart';
import '../models/models.dart';

/// Cash drawer (caja) of this device: the open session, if any, and what it
/// must contain.
class CashSessionProvider extends ChangeNotifier {
  final _db = DatabaseService();
  final DateTime Function() _now;

  CashSessionProvider({DateTime Function() now = DateTime.now}) : _now = now;

  CashSession? _session;
  CashSession? _lastClosed;
  CashExpectation? _expectation;
  List<Product> _catalog = const [];
  List<InventoryLine>? _inventory;
  bool _isLoaded = false;

  CashSession? get session => _session;

  /// Latest closed session: what it left in the drawer is the next opening.
  CashSession? get lastClosed => _lastClosed;
  CashExpectation? get expectation => _expectation;

  /// Products held, sorted by name; what an opening would record.
  /// Empty when nothing was downloaded.
  List<Product> get catalog => _catalog;

  /// Movement of the open session; null when its opening inventory is
  /// not known (see [CashSession.inventoryStatus]).
  List<InventoryLine>? get inventory => _inventory;

  /// False until the first [refresh], when the state is still unknown.
  bool get isLoaded => _isLoaded;

  bool get isOpen => _session != null;
  bool get isOpenToday => _session?.isFromDay(_now()) ?? false;

  /// Opened on another day and never closed: it must be closed before selling.
  bool get isStale => isOpen && !isOpenToday;

  Future<void> refresh() async {
    final session = await _db.getOpenCashSession();
    final expectation = session == null ? null : await _db.getCashExpectation(session);
    final inventory = session == null ? null : await _db.getSessionInventory(session.id);
    _catalog = (await _db.getProducts())
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _lastClosed = (await _db.getClosedCashSessions(limit: 1)).firstOrNull;
    _expectation = expectation;
    _inventory = inventory;
    _session = session;
    _isLoaded = true;
    notifyListeners();
  }

  Future<void> open({required CashCount bills, required double coins, required String user}) async {
    await _db.openCashSession(CashSession(
      openedAt: _now(),
      openedBy: user,
      openingBills: bills.breakdown,
      openingCoins: coins,
    ));
    await refresh();
  }

  /// Closes the open session and returns it with its closing snapshot.
  Future<CashSession> close({
    required CashCount bills,
    required double coins,
    required String user,
    String? notes,
    CashHandover? handover,
  }) async {
    final session = _session;
    if (session == null) throw const CashSessionException('No hay una caja abierta.');
    final closed = await _db.closeCashSession(
      id: session.id,
      countedBills: bills.breakdown,
      countedCoins: coins,
      closedAt: _now(),
      closedBy: user,
      notes: notes,
      handover: handover,
    );
    await refresh();
    return closed;
  }
}
