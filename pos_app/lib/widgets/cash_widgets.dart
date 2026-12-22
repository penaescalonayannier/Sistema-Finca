import 'package:flutter/material.dart';

import '../models/models.dart';
import '../utils/money.dart';
import '../utils/number_input.dart';

/// Amount typed in a coins field: empty is 0, null when it is not valid.
double? parseCoins(String text) {
  final value = parseDecimalInput(text) ?? 0;
  return value.isFinite && value >= 0 ? toCents(value) / 100 : null;
}

/// Coins (and anything below the smallest bill) counted as an amount.
class CoinsField extends StatelessWidget {
  final Key fieldKey;
  final TextEditingController controller;
  final VoidCallback onChanged;

  const CoinsField({
    super.key,
    required this.fieldKey,
    required this.controller,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      key: fieldKey,
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      decoration: InputDecoration(
        labelText: 'Monedas y billetes menores de \$$smallestBill',
        prefixText: '\$ ',
        errorText: parseCoins(controller.text) == null ? 'Importe no válido' : null,
      ),
      onChanged: (_) => onChanged(),
    );
  }
}

/// "Label ........ value" row.
class CashRow extends StatelessWidget {
  final String label;
  final String value;
  final String? valueKey;
  final bool bold;
  final Color? color;

  const CashRow(this.label, this.value, {super.key, this.valueKey, this.bold = false, this.color});

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: bold ? 17 : 15,
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      color: color,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: 8),
          Text(value, key: valueKey == null ? null : Key(valueKey!), style: style),
        ],
      ),
    );
  }
}

/// Expected cash: opening, cash sales, transfers and the resulting total.
class CashSummaryCard extends StatelessWidget {
  final double openingTotal;
  final double cashSales;
  final double transferSales;
  final int salesCount;
  final double expectedTotal;

  const CashSummaryCard({
    super.key,
    required this.openingTotal,
    required this.cashSales,
    required this.transferSales,
    required this.salesCount,
    required this.expectedTotal,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            CashRow('Saldo inicial', formatMoney(openingTotal), valueKey: 'caja-opening-total'),
            CashRow('Ventas en efectivo', formatMoney(cashSales), valueKey: 'caja-cash-sales'),
            const Divider(),
            CashRow('Debe haber en caja', formatMoney(expectedTotal),
                valueKey: 'caja-expected-total', bold: true, color: Colors.green.shade800),
            const Divider(),
            CashRow('Transferencias (no entran en caja)', formatMoney(transferSales),
                valueKey: 'caja-transfer-sales', color: Colors.grey.shade700),
            CashRow('Cobros realizados', '$salesCount',
                valueKey: 'caja-sales-count', color: Colors.grey.shade700),
          ],
        ),
      ),
    );
  }
}

/// Expected bills and coins; with a count, also counted and difference.
/// Cell keys: `caja-row-<bill|coins>-expected|counted|difference`.
class CashBreakdownTable extends StatelessWidget {
  final Map<int, int> expectedBills;
  final double expectedCoins;
  final Map<int, int>? countedBills;
  final double? countedCoins;

  const CashBreakdownTable({
    super.key,
    required this.expectedBills,
    required this.expectedCoins,
    this.countedBills,
    this.countedCoins,
  });

  @override
  Widget build(BuildContext context) {
    final counted = countedBills;
    final bills = [
      for (final d in denominaciones.reversed)
        if ((expectedBills[d] ?? 0) != 0 || (counted?[d] ?? 0) != 0) d,
    ];
    final coins = countedCoins ?? 0;
    final coinsDifference = (toCents(coins) - toCents(expectedCoins)) / 100;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            _row(['Billete', 'Esperado', if (counted != null) ...['Contado', 'Diferencia']], header: true),
            for (final d in bills)
              _row(
                [
                  '\$$d',
                  '${expectedBills[d] ?? 0}',
                  if (counted != null) ...[
                    '${counted[d] ?? 0}',
                    _signed((counted[d] ?? 0) - (expectedBills[d] ?? 0)),
                  ],
                ],
                id: '$d',
                differs: counted != null && (counted[d] ?? 0) != (expectedBills[d] ?? 0),
              ),
            _row(
              [
                'Monedas',
                formatMoney(expectedCoins),
                if (counted != null) ...[
                  formatMoney(coins),
                  '${coinsDifference > 0 ? '+' : ''}${formatMoney(coinsDifference)}',
                ],
              ],
              id: 'coins',
              differs: counted != null && toCents(coinsDifference) != 0,
            ),
          ],
        ),
      ),
    );
  }

  static String _signed(int value) => value > 0 ? '+$value' : '$value';

  static TableRow _row(List<String> cells, {String? id, bool header = false, bool differs = false}) {
    const names = ['label', 'expected', 'counted', 'difference'];
    return TableRow(
      children: [
        for (var i = 0; i < cells.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Text(
              cells[i],
              key: id == null ? null : Key('caja-row-$id-${names[i]}'),
              textAlign: i == 0 ? TextAlign.start : TextAlign.end,
              style: TextStyle(
                fontSize: header ? 12 : 14,
                fontWeight: header || i == 0 ? FontWeight.bold : FontWeight.normal,
                color: header
                    ? Colors.grey.shade700
                    : differs && i == 3
                        ? Colors.orange.shade900
                        : null,
              ),
            ),
          ),
      ],
    );
  }
}

/// "Cuadra", "Sobrante $x" or "Faltante $x".
class CashResultBanner extends StatelessWidget {
  final double difference;

  const CashResultBanner({super.key, required this.difference});

  @override
  Widget build(BuildContext context) {
    final cents = toCents(difference);
    final MaterialColor color = cents == 0
        ? Colors.green
        : cents > 0
            ? Colors.orange
            : Colors.red;
    final label = cashResultLabel(difference);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: color.shade50, borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Icon(cents == 0 ? Icons.check_circle : Icons.error_outline, color: color.shade700),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              cents == 0 ? label : '$label ${formatMoney(difference.abs())}',
              key: const Key('caja-result'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color.shade900),
            ),
          ),
        ],
      ),
    );
  }
}
