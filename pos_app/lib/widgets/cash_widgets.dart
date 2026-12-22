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

/// Expected bills and coins. Quantities of bills and money never share a
/// column: without a count each bill shows its quantity and its amount; with a
/// count, the bills are compared first and the money in its own block below.
/// Cell keys: `caja-row-<bill|bills|coins|total>-expected|counted|difference|amount`.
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
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (counted == null) ..._expectedOnly(bills) else ..._compared(bills, counted),
            if (bills.any((d) => (expectedBills[d] ?? 0) < 0))
              const _TableNote(
                'Una cantidad negativa indica que se entregaron de vuelto más billetes de los registrados en caja.',
                key: Key('caja-negative-note'),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _expectedOnly(List<int> bills) => [
        const _TableTitle('Dinero que debe haber'),
        _table([
          _row(['Billete', 'Cantidad', 'Importe'], header: true),
          for (final d in bills)
            _row(
              ['\$$d', '${expectedBills[d] ?? 0}', formatMoney(d * (expectedBills[d] ?? 0).toDouble())],
              keys: ['caja-row-$d-label', 'caja-row-$d-expected', 'caja-row-$d-amount'],
            ),
          _row(['Monedas', '', formatMoney(expectedCoins)], keys: [null, null, 'caja-row-coins-expected']),
          _row(['Total', '', formatMoney(billsAmount(expectedBills) + expectedCoins)],
              keys: [null, null, 'caja-row-total-expected'], total: true),
        ]),
      ];

  List<Widget> _compared(List<int> bills, Map<int, int> counted) {
    final expectedAmount = billsAmount(expectedBills);
    final countedAmount = billsAmount(counted);
    final coins = countedCoins ?? 0;
    final squares = toCents(countedAmount + coins) == toCents(expectedAmount + expectedCoins);
    final billsDiffer = bills.any((d) => (counted[d] ?? 0) != (expectedBills[d] ?? 0));
    return [
      if (bills.isNotEmpty) ...[
        const _TableTitle('Cantidad de billetes'),
        _table([
          _row(['Billete', 'Debe haber', 'Contado', 'Diferencia'], header: true),
          for (final d in bills) _billRow(d, expectedBills[d] ?? 0, counted[d] ?? 0),
        ]),
        const SizedBox(height: 16),
      ],
      const _TableTitle('Dinero'),
      _table([
        _row(['', 'Debe haber', 'Contado', 'Diferencia'], header: true),
        _moneyRow('Billetes', 'bills', expectedAmount, countedAmount),
        _moneyRow('Monedas', 'coins', expectedCoins, coins),
        _moneyRow('Total', 'total', expectedAmount + expectedCoins, countedAmount + coins, total: true),
      ]),
      if (squares && billsDiffer)
        const _TableNote(
          'El dinero cuadra. Solo cambia con qué billetes está formado.',
          key: Key('caja-bills-differ-note'),
        ),
    ];
  }

  static List<String> _keys(String id) =>
      [for (final name in const ['label', 'expected', 'counted', 'difference']) 'caja-row-$id-$name'];

  static TableRow _billRow(int bill, int expected, int counted) {
    final difference = counted - expected;
    return _row(['\$$bill', '$expected', '$counted', '${difference > 0 ? '+' : ''}$difference'],
        keys: _keys('$bill'), differs: difference != 0);
  }

  static TableRow _moneyRow(String label, String id, double expected, double counted, {bool total = false}) {
    final cents = toCents(counted) - toCents(expected);
    return _row(
      [label, formatMoney(expected), formatMoney(counted), '${cents > 0 ? '+' : ''}${formatMoney(cents / 100)}'],
      keys: _keys(id),
      differs: cents != 0,
      total: total,
    );
  }

  static Widget _table(List<TableRow> rows) => Table(
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        columnWidths: const {0: FlexColumnWidth(0.8)},
        children: rows,
      );

  /// The last of four cells is the difference, highlighted when it [differs].
  static TableRow _row(
    List<String> cells, {
    List<String?>? keys,
    bool header = false,
    bool differs = false,
    bool total = false,
  }) {
    return TableRow(
      decoration: BoxDecoration(
        color: total ? Colors.grey.shade100 : null,
        border: Border(bottom: BorderSide(color: header ? Colors.grey.shade400 : Colors.grey.shade200)),
      ),
      children: [
        for (var i = 0; i < cells.length; i++)
          // A FittedBox cannot lay out an empty text.
          if (cells[i].isEmpty) const SizedBox.shrink() else Padding(
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            // Large amounts shrink instead of wrapping in the middle of a number.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: i == 0 ? Alignment.centerLeft : Alignment.centerRight,
              child: Text(
                cells[i],
                key: keys?[i] == null ? null : Key(keys![i]!),
                style: TextStyle(
                  fontSize: header ? 12 : 14,
                  fontWeight: header || total || i == 0 ? FontWeight.bold : FontWeight.normal,
                  color: header
                      ? Colors.grey.shade700
                      : differs && i == 3
                          ? Colors.orange.shade900
                          : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _TableTitle extends StatelessWidget {
  final String text;

  const _TableTitle(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      );
}

class _TableNote extends StatelessWidget {
  final String text;

  const _TableNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text, style: TextStyle(fontSize: 12, color: Colors.grey.shade700)),
      );
}

/// Cash given to another person at closing, and what stayed in the drawer.
class CashHandoverCard extends StatelessWidget {
  final CashSession session;

  const CashHandoverCard({super.key, required this.session});

  @override
  Widget build(BuildContext context) {
    final handover = session.handover;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (handover != null) ...[
              const _TableTitle('Salida de caja'),
              Text('Recibió: ${handover.recipient}', key: const Key('handover-recipient')),
              const SizedBox(height: 4),
              for (final d in denominaciones.reversed)
                if ((handover.bills[d] ?? 0) > 0)
                  CashRow('${handover.bills[d]} × \$$d', formatMoney(d * handover.bills[d]!.toDouble())),
              if (toCents(handover.coins) > 0) CashRow('Monedas', formatMoney(handover.coins)),
              const Divider(),
              CashRow('Entregado', formatMoney(handover.total), valueKey: 'handover-total', bold: true),
            ],
            CashRow('Queda en caja', formatMoney(session.remainingTotal),
                valueKey: 'handover-remaining', bold: true, color: Colors.green.shade800),
            const _TableNote('Es el saldo inicial propuesto para la próxima apertura.'),
          ],
        ),
      ),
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
