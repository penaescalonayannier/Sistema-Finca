import 'package:flutter/material.dart';

import '../models/models.dart';
import '../utils/money.dart';

/// Two-column grid to count bills; keys are
/// `<keyPrefix>-<bill>-plus|minus|count|subtotal`. [current] is read on every
/// tap, so quick taps never work on stale counts.
class BillCountGrid extends StatelessWidget {
  final String keyPrefix;
  final CashCount Function() current;
  final ValueChanged<CashCount> onChanged;

  /// Bills shown, by default all of them.
  final List<int> bills;

  const BillCountGrid({
    super.key,
    required this.keyPrefix,
    required this.current,
    required this.onChanged,
    this.bills = denominaciones,
  });

  Future<void> _editCount(BuildContext context, int denominacion) async {
    final value = await showDialog<int>(
      context: context,
      builder: (_) => _CountDialog(denominacion: denominacion, initial: current().countOf(denominacion)),
    );
    if (value != null && context.mounted) {
      onChanged(current().withCount(denominacion, value));
    }
  }

  @override
  Widget build(BuildContext context) {
    final counts = current();
    Widget tile(int d) => _BillTile(
          keyPrefix: keyPrefix,
          denominacion: d,
          count: counts.countOf(d),
          subtotal: counts.subtotal(d),
          onMinus: () => onChanged(current().decrement(d)),
          onPlus: () => onChanged(current().increment(d)),
          onEdit: () => _editCount(context, d),
        );
    return Column(
      children: [
        for (var i = 0; i < bills.length; i += 2)
          Row(
            children: [
              Expanded(child: tile(bills[i])),
              const SizedBox(width: 6),
              Expanded(child: i + 1 < bills.length ? tile(bills[i + 1]) : const SizedBox.shrink()),
            ],
          ),
      ],
    );
  }
}

/// One bill: "$100", subtotal, and − count + (the count can be typed).
class _BillTile extends StatelessWidget {
  final String keyPrefix;
  final int denominacion;
  final int count;
  final double subtotal;
  final VoidCallback onMinus;
  final VoidCallback onPlus;
  final VoidCallback onEdit;

  const _BillTile({
    required this.keyPrefix,
    required this.denominacion,
    required this.count,
    required this.subtotal,
    required this.onMinus,
    required this.onPlus,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      color: count > 0 ? Colors.green.shade50 : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
        child: Column(
          children: [
            Row(
              children: [
                Text('\$$denominacion', style: const TextStyle(fontWeight: FontWeight.bold)),
                const Spacer(),
                Text(
                  formatMoney(subtotal),
                  key: Key('$keyPrefix-$denominacion-subtotal'),
                  style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                ),
              ],
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  key: Key('$keyPrefix-$denominacion-minus'),
                  visualDensity: VisualDensity.compact,
                  onPressed: count > 0 ? onMinus : null,
                  icon: const Icon(Icons.remove_circle_outline),
                ),
                InkWell(
                  key: Key('$keyPrefix-$denominacion-count'),
                  onTap: onEdit,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    child: Text('$count', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ),
                IconButton(
                  key: Key('$keyPrefix-$denominacion-plus'),
                  visualDensity: VisualDensity.compact,
                  onPressed: onPlus,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Typed count of one bill; owns its controller so it outlives the pop animation.
class _CountDialog extends StatefulWidget {
  final int denominacion;
  final int initial;

  const _CountDialog({required this.denominacion, required this.initial});

  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  // Empty for 0 so the seller types right away; otherwise fully selected so
  // typing replaces it.
  late final TextEditingController _controller = widget.initial == 0
      ? TextEditingController()
      : TextEditingController.fromValue(TextEditingValue(
          text: '${widget.initial}',
          selection: TextSelection(baseOffset: 0, extentOffset: '${widget.initial}'.length),
        ));

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Empty means 0; text that is not a number leaves the count unchanged.
  void _accept() {
    final text = _controller.text.trim();
    Navigator.pop(context, text.isEmpty ? 0 : int.tryParse(text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Billetes de \$${widget.denominacion}'),
      content: TextField(
        key: const Key('bill-count-input'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Cantidad'),
        onSubmitted: (_) => _accept(),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        ElevatedButton(onPressed: _accept, child: const Text('Aceptar')),
      ],
    );
  }
}
