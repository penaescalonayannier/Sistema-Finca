import 'dart:convert';
import 'dart:math' as math;

import 'package:uuid/uuid.dart';

/// Payment method of a Población sale; mirrors backend FormaPago.
enum FormaPago {
  efectivo,
  transferencia;

  String get apiValue => name.toUpperCase();

  String get label => switch (this) {
        FormaPago.efectivo => 'Efectivo',
        FormaPago.transferencia => 'Transferencia',
      };

  static FormaPago? fromApi(String? value) {
    for (final forma in FormaPago.values) {
      if (forma.apiValue == value) return forma;
    }
    return null;
  }
}

/// Bills accepted by the cash calculator (and validated by the backend).
const List<int> denominaciones = [5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000];

/// Tolerance for comparing money amounts with cents.
const double _epsilon = 0.005;

/// Number of bills of each denomination counted by the seller. Immutable.
class CashCount {
  final Map<int, int> _counts;

  const CashCount([Map<int, int> counts = const {}]) : _counts = counts;

  int countOf(int denominacion) => _counts[denominacion] ?? 0;

  double subtotal(int denominacion) => (denominacion * countOf(denominacion)).toDouble();

  double get received => _counts.entries.fold(0.0, (sum, e) => sum + e.key * e.value);

  /// recibido − total, never negative.
  double change(double total) => math.max(0, _round(received - total));

  /// total − recibido, never negative.
  double missing(double total) => math.max(0, _round(total - received));

  bool canConfirm(double total) => received + _epsilon >= total;

  /// Bills with a count, ordered by denomination.
  Map<int, int> get breakdown => {
        for (final d in denominaciones)
          if (countOf(d) > 0) d: countOf(d),
      };

  CashCount withCount(int denominacion, int count) {
    if (!denominaciones.contains(denominacion)) {
      throw ArgumentError.value(denominacion, 'denominacion', 'Billete no permitido');
    }
    return CashCount({..._counts, denominacion: math.max(0, count)});
  }

  CashCount increment(int denominacion) => withCount(denominacion, countOf(denominacion) + 1);

  CashCount decrement(int denominacion) => withCount(denominacion, countOf(denominacion) - 1);

  /// Both counts together (e.g. the drawer plus the bills just received).
  CashCount plus(CashCount other) => CashCount({
        for (final d in denominaciones)
          if (countOf(d) + other.countOf(d) > 0) d: countOf(d) + other.countOf(d),
      });

  CashCount cleared() => const CashCount();
}

final RegExp _referencePattern = RegExp(r'^[A-Za-z0-9-]{4,}$');

/// Bank reference of a transfer: trimmed, at least 4 letters, digits or dashes.
bool isValidTransferReference(String value) => _referencePattern.hasMatch(value.trim());

/// Result of comparing the transferred amount with the total to collect.
enum TransferAmountCheck {
  missing,
  invalid,
  valid,
  greater,
  smaller;

  /// Inline message under the amount field; null when there is nothing to say.
  String? get message => switch (this) {
        TransferAmountCheck.greater => 'El importe excede el total a cobrar',
        TransferAmountCheck.smaller => 'El importe es menor que el total a cobrar',
        TransferAmountCheck.invalid => 'Importe no válido',
        _ => null,
      };
}

/// Money in cents, so amounts are compared without floating-point noise.
int toCents(double value) => (value * 100).round();

/// The transferred [amount] must be exactly the [total] (to the cent).
TransferAmountCheck checkTransferAmount(double? amount, double total) {
  if (amount == null) return TransferAmountCheck.missing;
  if (!amount.isFinite) return TransferAmountCheck.invalid;
  final diff = toCents(amount) - toCents(total);
  if (diff > 0) return TransferAmountCheck.greater;
  if (diff < 0) return TransferAmountCheck.smaller;
  return TransferAmountCheck.valid;
}

/// Smallest bill. The change handed back in bills is the cambio rounded down
/// to a multiple of it; the rest (cents and anything below 5) goes in coins.
const int smallestBill = 5;

/// Part of [cambio] that must be handed back in bills.
double deliverableChange(double cambio) {
  if (cambio <= 0) return 0;
  const bill = smallestBill * 100;
  return (toCents(cambio) ~/ bill) * bill / 100;
}

/// Part of [cambio] that bills cannot cover (paid in coins or not given).
double changeRemainder(double cambio) => math.max(0, _round(cambio - deliverableChange(cambio)));

/// Fewest bills that hand back [cambio], largest first. Only a hint for the
/// cashier; the part below the smallest bill is left to coins.
Map<int, int> suggestChangeBills(double cambio) {
  var cents = toCents(deliverableChange(cambio));
  final result = <int, int>{};
  for (final bill in denominaciones.reversed) {
    final count = cents ~/ (bill * 100);
    if (count > 0) {
      result[bill] = count;
      cents -= count * bill * 100;
    }
  }
  return result;
}

/// Bills that hand back [cambio] using only the [available] ones, preferring
/// large bills; null when they cannot make the exact amount. Unlike a plain
/// greedy it backtracks: 60 with one 50 and three 20 gives 20 × 3.
/// The part below the smallest bill is left to coins.
Map<int, int>? suggestChangeFromDrawer(double cambio, CashCount available) {
  final bills = [
    for (final d in denominaciones.reversed)
      if (available.countOf(d) > 0) d,
  ];
  // Per position: total amount and gcd of that bill and all smaller ones,
  // used to discard impossible remainders without searching.
  final sums = List.filled(bills.length + 1, 0);
  final gcds = List.filled(bills.length + 1, 0);
  for (var i = bills.length - 1; i >= 0; i--) {
    sums[i] = sums[i + 1] + bills[i] * available.countOf(bills[i]);
    gcds[i] = bills[i].gcd(gcds[i + 1]);
  }

  final result = <int, int>{};
  final deadEnds = <(int, int)>{};
  bool search(int index, int amount) {
    if (amount == 0) return true;
    if (index == bills.length || amount > sums[index] || amount % gcds[index] != 0) return false;
    if (deadEnds.contains((index, amount))) return false;
    final bill = bills[index];
    for (var count = math.min(amount ~/ bill, available.countOf(bill)); count >= 0; count--) {
      final rest = amount - count * bill;
      if (rest > sums[index + 1]) break; // fewer of this bill only leaves more
      if (search(index + 1, rest)) {
        if (count > 0) result[bill] = count;
        return true;
      }
    }
    deadEnds.add((index, amount));
    return false;
  }

  if (!search(0, deliverableChange(cambio).round())) return null;
  return {
    for (final bill in bills)
      if (result.containsKey(bill)) bill: result[bill]!,
  };
}

/// Change (vuelto) handed back compared with the change that is due.
class ChangeCheck {
  final double cambio;
  final CashCount vuelto;

  const ChangeCheck({required this.cambio, required this.vuelto});

  bool get needsChange => toCents(cambio) > 0;

  /// Whether part of the change must be handed back in bills. Below the
  /// smallest bill the change is coins only and no bills are recorded.
  bool get needsBills => toCents(required) > 0;

  /// Change due in bills ("Vuelto a entregar").
  double get required => deliverableChange(cambio);

  /// Bills registered as handed back ("Vuelto registrado").
  double get registered => vuelto.received;

  double get remainder => changeRemainder(cambio);

  double get missing => math.max(0, (toCents(required) - toCents(registered)) / 100);

  double get excess => math.max(0, (toCents(registered) - toCents(required)) / 100);

  bool get isValid => toCents(registered) == toCents(required);
}

/// Bills as a JSON-ready object (denomination -> count).
Map<String, int> billsToJson(Map<int, int> bills) => {for (final e in bills.entries) '${e.key}': e.value};


/// Reads a stored JSON object written with [billsToJson].
Map<int, int>? parseBills(String? raw) => raw == null
    ? null
    : (jsonDecode(raw) as Map<String, dynamic>)
        .map((key, value) => MapEntry(int.parse(key), (value as num).toInt()));

double _round(double value) => (value * 100).roundToDouble() / 100;

/// Payment (cobro) of a whole Población checkout. The checkout may be split in
/// several sales; all of them reference this cobro by [id].
class Cobro {
  final String id;
  final FormaPago formaPago;
  final String? referencia;
  final double total;
  final double? recibido;
  final double? cambio;

  /// Denomination -> count; only for cash.
  final Map<int, int>? desglose;

  /// Bills handed back as change (denomination -> count); only for cash with
  /// change. Null when no change was due or it was not recorded (older sales).
  final Map<int, int>? desgloseVuelto;
  final DateTime createdAt;

  Cobro._({
    String? id,
    required this.formaPago,
    this.referencia,
    required this.total,
    this.recibido,
    this.cambio,
    this.desglose,
    this.desgloseVuelto,
    DateTime? createdAt,
  })  : id = id ?? const Uuid().v4(),
        createdAt = createdAt ?? DateTime.now();

  /// [importe] is the transferred amount; when given it must equal [total]
  /// and is stored as recibido with no change.
  factory Cobro.transfer({required double total, required String referencia, double? importe}) {
    if (!isValidTransferReference(referencia)) {
      throw ArgumentError.value(referencia, 'referencia', 'Referencia bancaria no válida');
    }
    if (importe != null && checkTransferAmount(importe, total) != TransferAmountCheck.valid) {
      throw ArgumentError.value(importe, 'importe', 'El importe debe ser igual al total a cobrar');
    }
    return Cobro._(
      formaPago: FormaPago.transferencia,
      referencia: referencia.trim(),
      total: total,
      recibido: importe == null ? null : _round(importe),
      cambio: importe == null ? null : 0,
    );
  }

  /// [vuelto] are the bills handed back; when given it must match the
  /// deliverable change (see [ChangeCheck]).
  factory Cobro.cash({required double total, required CashCount cash, CashCount? vuelto}) {
    if (!cash.canConfirm(total)) {
      throw ArgumentError('El efectivo recibido es menor que el total a cobrar');
    }
    final cambio = cash.change(total);
    final check = ChangeCheck(cambio: cambio, vuelto: vuelto ?? const CashCount());
    if (vuelto != null && !check.isValid) {
      throw ArgumentError('El vuelto entregado no coincide con el cambio');
    }
    return Cobro._(
      formaPago: FormaPago.efectivo,
      total: total,
      recibido: cash.received,
      cambio: cambio,
      desglose: cash.breakdown,
      desgloseVuelto: vuelto != null && check.needsChange ? vuelto.breakdown : null,
    );
  }

  /// Optional `cobro` of the POS sync payload.
  Map<String, dynamic> toApiJson() {
    return {
      'id': id,
      'formaPago': formaPago.apiValue,
      if (referencia != null) 'referencia': referencia,
      'total': total,
      if (recibido != null) 'recibido': recibido,
      if (cambio != null) 'cambio': cambio,
      if (desglose != null) 'desglose': billsToJson(desglose!),
      // Optional: older backends ignore it.
      if (desgloseVuelto != null) 'desgloseVuelto': billsToJson(desgloseVuelto!),
    };
  }

  Map<String, dynamic> toDbMap() {
    return {
      'id': id,
      'forma_pago': formaPago.apiValue,
      'referencia': referencia,
      'total': total,
      'recibido': recibido,
      'cambio': cambio,
      'desglose': desglose == null ? null : jsonEncode(billsToJson(desglose!)),
      'desglose_vuelto': desgloseVuelto == null ? null : jsonEncode(billsToJson(desgloseVuelto!)),
      'created_at': createdAt.toIso8601String(),
    };
  }

  factory Cobro.fromDbMap(Map<String, dynamic> map) {
    return Cobro._(
      id: map['id'] as String,
      formaPago: FormaPago.fromApi(map['forma_pago'] as String?) ?? FormaPago.efectivo,
      referencia: map['referencia'] as String?,
      total: (map['total'] as num).toDouble(),
      recibido: (map['recibido'] as num?)?.toDouble(),
      cambio: (map['cambio'] as num?)?.toDouble(),
      desglose: parseBills(map['desglose'] as String?),
      desgloseVuelto: parseBills(map['desglose_vuelto'] as String?),
      createdAt: DateTime.parse(map['created_at'] as String),
    );
  }
}

/// Count and amount of the sales of one payment method; null = no payment
/// recorded (older sales and non-Población destinos).
class PaymentMethodTotal {
  final FormaPago? formaPago;
  final int salesCount;
  final double totalAmount;

  const PaymentMethodTotal({required this.formaPago, required this.salesCount, required this.totalAmount});

  String get label => formaPago?.label ?? 'Sin forma de pago';
}
