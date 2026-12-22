import 'dart:convert';

import 'package:uuid/uuid.dart';

import 'payment.dart';

/// Rule of the cash drawer broken by the caller; [message] is shown as is.
class CashSessionException implements Exception {
  final String message;

  const CashSessionException(this.message);

  @override
  String toString() => message;
}

/// Whether the inventory held at the opening is known.
enum InventoryStatus {
  /// Opened before inventories were recorded (older app version).
  unsupported,

  /// Opened without a local catalog: the first download completes it.
  pending,

  /// Known; it may have no products.
  recorded;

  static InventoryStatus fromDb(String? value) =>
      InventoryStatus.values.firstWhere((s) => s.name == value, orElse: () => InventoryStatus.unsupported);
}

double billsAmount(Map<int, int> bills) =>
    bills.entries.fold(0.0, (sum, e) => sum + e.key * e.value);

double _amount(int cents) => cents / 100;

/// Cash taken out of the drawer at closing and given to another person.
class CashHandover {
  final String recipient;

  /// Denomination -> count.
  final Map<int, int> bills;
  final double coins;

  const CashHandover({required this.recipient, this.bills = const {}, this.coins = 0});

  double get total => _amount(toCents(billsAmount(bills)) + toCents(coins));

  /// Why it cannot be taken from the counted cash; null when it can.
  String? problem({required Map<int, int> countedBills, required double countedCoins}) {
    for (final e in bills.entries) {
      if (e.value < 0 || e.value > (countedBills[e.key] ?? 0)) {
        return 'No puede entregar más billetes de \$${e.key} que los contados (${countedBills[e.key] ?? 0}).';
      }
    }
    if (toCents(coins) < 0 || toCents(coins) > toCents(countedCoins)) {
      return 'No puede entregar más monedas que las contadas.';
    }
    if (toCents(total) == 0) return 'Indique el dinero que se entrega.';
    if (recipient.trim().isEmpty) return 'Escriba quién recibe el dinero.';
    return null;
  }
}

/// One day of the cash drawer (caja): opened with a counted balance and closed
/// with another count that must match the sales. The expected/counted fields
/// are the snapshot taken at closing and are null while it is open.
class CashSession {
  final String id;
  final DateTime openedAt;
  final String openedBy;

  /// Denomination -> count.
  final Map<int, int> openingBills;

  /// Coins and anything below the smallest bill, as an amount.
  final double openingCoins;

  final DateTime? closedAt;
  final String? closedBy;
  final Map<int, int>? countedBills;
  final double? countedCoins;
  final Map<int, int>? expectedBills;
  final double? expectedCoins;
  final double? expectedTotal;

  /// counted − expected: positive is a surplus, negative a shortage.
  final double? difference;
  final double? cashSales;
  final double? transferSales;

  /// Number of payments (one per customer checkout).
  final int? salesCount;
  final String? notes;

  /// Cash taken out at closing; null when everything stayed in the drawer.
  final CashHandover? handover;
  final InventoryStatus inventoryStatus;

  CashSession({
    String? id,
    required this.openedAt,
    required this.openedBy,
    this.openingBills = const {},
    this.openingCoins = 0,
    this.closedAt,
    this.closedBy,
    this.countedBills,
    this.countedCoins,
    this.expectedBills,
    this.expectedCoins,
    this.expectedTotal,
    this.difference,
    this.cashSales,
    this.transferSales,
    this.salesCount,
    this.notes,
    this.handover,
    this.inventoryStatus = InventoryStatus.pending,
  }) : id = id ?? const Uuid().v4();

  bool get isOpen => closedAt == null;

  double get openingTotal => _amount(toCents(billsAmount(openingBills)) + toCents(openingCoins));

  double? get countedTotal => countedBills == null
      ? null
      : _amount(toCents(billsAmount(countedBills!)) + toCents(countedCoins ?? 0));

  /// Bills left in the drawer after the closing: counted minus handed over.
  Map<int, int> get remainingBills => {
        for (final e in (countedBills ?? const <int, int>{}).entries)
          if (e.value - (handover?.bills[e.key] ?? 0) > 0) e.key: e.value - (handover?.bills[e.key] ?? 0),
      };

  double get remainingCoins => _amount(toCents(countedCoins ?? 0) - toCents(handover?.coins ?? 0));

  double get remainingTotal => _amount(toCents(billsAmount(remainingBills)) + toCents(remainingCoins));

  /// Whether it was opened on the local day of [now].
  bool isFromDay(DateTime now) =>
      openedAt.year == now.year && openedAt.month == now.month && openedAt.day == now.day;

  /// Copy closed with the given count; [expectation] is stored as snapshot.
  CashSession close({
    required CashExpectation expectation,
    required Map<int, int> countedBills,
    required double countedCoins,
    required DateTime closedAt,
    required String closedBy,
    String? notes,
    CashHandover? handover,
  }) {
    final check = CashCheck(expectation: expectation, bills: countedBills, coins: countedCoins);
    return CashSession(
      id: id,
      openedAt: openedAt,
      openedBy: openedBy,
      openingBills: openingBills,
      openingCoins: openingCoins,
      closedAt: closedAt,
      closedBy: closedBy,
      countedBills: countedBills,
      countedCoins: countedCoins,
      expectedBills: expectation.bills,
      expectedCoins: expectation.coins,
      expectedTotal: expectation.total,
      difference: check.difference,
      cashSales: expectation.cashSales,
      transferSales: expectation.transferSales,
      salesCount: expectation.salesCount,
      notes: notes,
      handover: handover,
      inventoryStatus: inventoryStatus,
    );
  }

  static const String statusOpen = 'OPEN';
  static const String statusClosed = 'CLOSED';

  Map<String, Object?> toDbMap() => {
        'id': id,
        'status': isOpen ? statusOpen : statusClosed,
        'opened_at': openedAt.toIso8601String(),
        'opened_by': openedBy,
        'opening_bills': _encode(openingBills),
        'opening_coins': openingCoins,
        'opening_total': openingTotal,
        'closed_at': closedAt?.toIso8601String(),
        'closed_by': closedBy,
        'counted_bills': _encode(countedBills),
        'counted_coins': countedCoins,
        'expected_bills': _encode(expectedBills),
        'expected_coins': expectedCoins,
        'expected_total': expectedTotal,
        'difference': difference,
        'cash_sales': cashSales,
        'transfer_sales': transferSales,
        'sales_count': salesCount,
        'notes': notes,
        'handover_to': handover?.recipient,
        'handover_bills': _encode(handover?.bills),
        'handover_coins': handover?.coins,
        'inventory_status': inventoryStatus.name,
      };

  factory CashSession.fromDbMap(Map<String, Object?> map) {
    double? amount(String key) => (map[key] as num?)?.toDouble();
    return CashSession(
      id: map['id'] as String,
      openedAt: DateTime.parse(map['opened_at'] as String),
      openedBy: map['opened_by'] as String,
      openingBills: parseBills(map['opening_bills'] as String?) ?? const {},
      openingCoins: amount('opening_coins') ?? 0,
      closedAt: map['closed_at'] == null ? null : DateTime.parse(map['closed_at'] as String),
      closedBy: map['closed_by'] as String?,
      countedBills: parseBills(map['counted_bills'] as String?),
      countedCoins: amount('counted_coins'),
      expectedBills: parseBills(map['expected_bills'] as String?),
      expectedCoins: amount('expected_coins'),
      expectedTotal: amount('expected_total'),
      difference: amount('difference'),
      cashSales: amount('cash_sales'),
      transferSales: amount('transfer_sales'),
      salesCount: map['sales_count'] as int?,
      notes: map['notes'] as String?,
      handover: map['handover_to'] == null
          ? null
          : CashHandover(
              recipient: map['handover_to'] as String,
              bills: parseBills(map['handover_bills'] as String?) ?? const {},
              coins: amount('handover_coins') ?? 0,
            ),
      inventoryStatus: InventoryStatus.fromDb(map['inventory_status'] as String?),
    );
  }

  static String? _encode(Map<int, int>? bills) => bills == null ? null : jsonEncode(billsToJson(bills));
}

/// What the drawer must contain: opening balance plus the cash sales.
/// Transfers are informative and never enter the drawer.
class CashExpectation {
  final double openingTotal;
  final double cashSales;
  final double transferSales;
  final int salesCount;

  /// Denomination -> count. A negative count means that more bills went out as
  /// change than the drawer was known to hold; it is kept visible.
  final Map<int, int> bills;
  final double coins;
  final double total;

  const CashExpectation._({
    required this.openingTotal,
    required this.cashSales,
    required this.transferSales,
    required this.salesCount,
    required this.bills,
    required this.coins,
    required this.total,
  });

  factory CashExpectation.of(CashSession session, Iterable<Cobro> cobros) {
    final bills = Map<int, int>.of(session.openingBills);
    void move(Map<int, int> moved, int sign) =>
        moved.forEach((bill, count) => bills[bill] = (bills[bill] ?? 0) + sign * count);

    var cash = 0, transfer = 0, count = 0;
    for (final cobro in cobros) {
      count++;
      if (cobro.formaPago == FormaPago.transferencia) {
        transfer += toCents(cobro.total);
        continue;
      }
      final cambio = cobro.cambio ?? 0;
      // Cash that stays in the drawer. Same as the total, but already rounded
      // to the cents that really changed hands.
      cash += cobro.recibido == null ? toCents(cobro.total) : toCents(cobro.recibido!) - toCents(cambio);
      move(cobro.desglose ?? const {}, 1);
      move(cobro.desgloseVuelto ?? suggestChangeBills(cambio), -1);
    }

    final total = toCents(session.openingTotal) + cash;
    bills.removeWhere((_, count) => count == 0);
    return CashExpectation._(
      openingTotal: session.openingTotal,
      cashSales: _amount(cash),
      transferSales: _amount(transfer),
      salesCount: count,
      bills: {
        for (final d in denominaciones)
          if (bills.containsKey(d)) d: bills[d]!,
      },
      // Opening coins minus the change handed back in coins.
      coins: _amount(total - toCents(billsAmount(bills))),
      total: _amount(total),
    );
  }

  /// Bills that can be handed back as change (never negative).
  CashCount get availableBills => CashCount({
        for (final e in bills.entries)
          if (e.value > 0) e.key: e.value,
      });
}

/// Count of the drawer compared with what is expected.
class CashCheck {
  final CashExpectation expectation;
  final Map<int, int> bills;
  final double coins;

  const CashCheck({required this.expectation, required this.bills, required this.coins});

  double get counted => _amount(_countedCents);

  int get _countedCents => toCents(billsAmount(bills)) + toCents(coins);

  /// counted − expected.
  double get difference => _amount(_countedCents - toCents(expectation.total));

  bool get squares => toCents(difference) == 0;
}

/// "Cuadra", "Sobrante" or "Faltante" for a counted − expected [difference].
String cashResultLabel(double difference) => switch (toCents(difference)) {
      0 => 'Cuadra',
      > 0 => 'Sobrante',
      _ => 'Faltante',
    };
