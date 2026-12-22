import 'sale.dart';

/// Inclusive range of local calendar days used by the sales report.
class DayRange {
  final DateTime from;
  final DateTime to;

  DayRange(DateTime from, DateTime to)
      : from = DateTime(from.year, from.month, from.day),
        to = DateTime(to.year, to.month, to.day);

  factory DayRange.today([DateTime? now]) {
    final day = now ?? DateTime.now();
    return DayRange(day, day);
  }

  /// First instant included: [from] at 00:00 (local).
  DateTime get start => from;

  /// First instant excluded: the day after [to] at 00:00 (local, DST safe).
  DateTime get endExclusive => DateTime(to.year, to.month, to.day + 1);

  bool get isSingleDay => from == to;

  @override
  bool operator ==(Object other) => other is DayRange && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// Totals of a date range.
class SalesSummary {
  final int salesCount;
  final double totalAmount;

  /// Sales of the range not yet on the server (pending + error).
  final int unsyncedCount;

  /// Sale amount of the lines that have a cost; the base of utility and margin.
  final double costedAmount;

  /// Cost of the lines that have a cost. Lines without cost are not counted as 0.
  final double costAmount;

  /// Number of lines with a cost.
  final int costedLines;

  /// Distinct products with at least one line without cost.
  final int uncostedProducts;

  const SalesSummary({
    required this.salesCount,
    required this.totalAmount,
    required this.unsyncedCount,
    this.costedAmount = 0,
    this.costAmount = 0,
    this.costedLines = 0,
    this.uncostedProducts = 0,
  });

  bool get hasCost => costedLines > 0;

  /// Sale minus cost over the lines with cost; null when no line has a cost.
  double? get utility => hasCost ? costedAmount - costAmount : null;

  /// Utility over the sale amount of the lines with cost, as a percentage.
  /// Null when no line has a cost or that sale amount is 0 (no division by zero).
  double? get marginPercent {
    final value = utility;
    if (value == null || costedAmount == 0) return null;
    return value / costedAmount * 100;
  }
}

/// Count and amount of the sales of one destino.
class DestinoTotal {
  final DestinoSalida destino;
  final int salesCount;
  final double totalAmount;

  const DestinoTotal({
    required this.destino,
    required this.salesCount,
    required this.totalAmount,
  });
}

/// A sale with the display names of the workers of its items.
class SalesReportEntry {
  final Sale sale;

  /// trabajadorId -> cached name, or the id itself when the worker is not cached.
  final Map<String, String> workerNames;

  const SalesReportEntry({required this.sale, required this.workerNames});

  String? workerNameFor(SaleItem item) =>
      item.trabajadorId == null ? null : workerNames[item.trabajadorId] ?? item.trabajadorId;

  /// Distinct worker names of the sale, in item order.
  List<String> get workers {
    final names = <String>[];
    for (final item in sale.items) {
      final name = workerNameFor(item);
      if (name != null && !names.contains(name)) names.add(name);
    }
    return names;
  }
}
