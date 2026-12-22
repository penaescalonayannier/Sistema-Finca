import 'package:flutter/material.dart';

import '../models/models.dart';
import '../utils/money.dart';
import '../utils/number_input.dart';
import '../widgets/bill_count_grid.dart';

/// Payment step of a Población checkout. Pops the [Cobro] when confirmed and
/// null when cancelled.
class PaymentScreen extends StatefulWidget {
  final double total;

  /// When true the cashier records, bill by bill, the change handed back and
  /// confirming requires it to match ("Vuelto entregado" grid). Disabled by
  /// default: the cashier only confirms that the change was handed back.
  /// The grid code is kept so it can be enabled again.
  final bool recordChangeBills;

  /// Bills in the cash drawer before this payment. When given, the change is
  /// suggested from the bills really available (drawer + received) and stored
  /// as handed back. Null: the suggestion ignores availability and the change
  /// bills are not recorded.
  final CashCount? drawer;

  const PaymentScreen({super.key, required this.total, this.recordChangeBills = false, this.drawer});

  @override
  State<PaymentScreen> createState() => _PaymentScreenState();
}

class _PaymentScreenState extends State<PaymentScreen> {
  FormaPago _forma = FormaPago.efectivo;
  CashCount _cash = const CashCount();

  /// Bills handed back as change ("Vuelto entregado").
  CashCount _vuelto = const CashCount();
  final _referenceController = TextEditingController();
  final _amountController = TextEditingController();
  bool _confirmed = false;

  @override
  void dispose() {
    _referenceController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  bool get _canConfirm => switch (_forma) {
        FormaPago.efectivo =>
          _cash.canConfirm(widget.total) && (!widget.recordChangeBills || _change.isValid),
        FormaPago.transferencia => isValidTransferReference(_referenceController.text) &&
            _amountCheck == TransferAmountCheck.valid,
      };

  ChangeCheck get _change => ChangeCheck(cambio: _cash.change(widget.total), vuelto: _vuelto);

  /// Updates the received bills. The change counts are kept (and re-validated)
  /// while change in bills is due, and cleared when it no longer is.
  void _setCash(CashCount cash) {
    setState(() {
      _cash = cash;
      if (!_change.needsBills) _vuelto = _vuelto.cleared();
    });
  }

  void _setVuelto(CashCount vuelto) => setState(() => _vuelto = vuelto);

  void _clearAll() => setState(() {
        _cash = _cash.cleared();
        _vuelto = _vuelto.cleared();
      });

  TransferAmountCheck get _amountCheck =>
      checkTransferAmount(parseDecimalInput(_amountController.text), widget.total);

  Future<void> _confirm() async {
    if (_confirmed || !_canConfirm) return;
    _confirmed = true;
    CashCount? vuelto = widget.recordChangeBills ? _vuelto : null;
    if (_forma == FormaPago.efectivo && !widget.recordChangeBills && _change.needsChange) {
      final drawer = widget.drawer;
      final fromDrawer =
          drawer == null ? null : suggestChangeFromDrawer(_change.cambio, drawer.plus(_cash));
      final delivered = await _askChangeDelivered(
        _change,
        fromDrawer ?? suggestChangeBills(_change.cambio),
        notEnoughBills: drawer != null && fromDrawer == null,
      );
      if (!mounted) return;
      if (delivered != true) {
        _confirmed = false;
        return;
      }
      if (fromDrawer != null && _change.needsBills) vuelto = CashCount(fromDrawer);
    }
    final cobro = switch (_forma) {
      FormaPago.efectivo => Cobro.cash(
          total: widget.total,
          cash: _cash,
          vuelto: vuelto,
        ),
      FormaPago.transferencia =>
        Cobro.transfer(
          total: widget.total,
          referencia: _referenceController.text,
          importe: parseDecimalInput(_amountController.text),
        ),
    };
    Navigator.pop(context, cobro);
  }

  /// Asks the cashier to hand back the change before finishing the sale.
  /// Shows the amount and the suggested [bills], one per row, with a warning
  /// when the drawer cannot make the exact change.
  Future<bool?> _askChangeDelivered(ChangeCheck change, Map<int, int> bills,
      {required bool notEnoughBills}) {
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
        contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
        title: Row(
          children: [
            Icon(Icons.payments_outlined, color: Colors.green.shade700),
            const SizedBox(width: 8),
            const Expanded(child: Text('Entregue el vuelto')),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.green.shade50,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Text('Vuelto', style: TextStyle(color: Colors.green.shade800)),
                      Text(
                        formatMoney(change.cambio),
                        key: const Key('change-dialog-amount'),
                        style: TextStyle(
                          fontSize: 34,
                          fontWeight: FontWeight.bold,
                          color: Colors.green.shade700,
                        ),
                      ),
                    ],
                  ),
                ),
                if (notEnoughBills) ...[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('change-not-enough-bills'),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      border: Border.all(color: Colors.orange.shade300),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'La caja no tiene los billetes exactos para este vuelto. '
                      'Consiga cambio antes de entregarlo; el desglose es solo una referencia.',
                      style: TextStyle(color: Colors.orange.shade900, fontSize: 13),
                    ),
                  ),
                ],
                if (bills.isNotEmpty || change.remainder > 0) ...[
                  const SizedBox(height: 16),
                  Text('Entregue así',
                      style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey.shade800)),
                  const SizedBox(height: 8),
                  for (final entry in bills.entries) _changeBillRow(entry.key, entry.value),
                  if (change.remainder > 0) _changeCoinsRow(change.remainder),
                ],
                const SizedBox(height: 12),
                Text(
                  'Confirme cuando haya entregado el vuelto al cliente.',
                  style: TextStyle(color: Colors.grey.shade700, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('VOLVER')),
          ElevatedButton.icon(
            key: const Key('change-delivered'),
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.check),
            label: const Text('VUELTO ENTREGADO'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  /// One suggested bill: a banknote-like chip, how many, and the subtotal.
  Widget _changeBillRow(int bill, int count) {
    return Container(
      key: Key('change-suggest-$bill'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Container(
            width: 68,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              color: Colors.green.shade100,
              border: Border.all(color: Colors.green.shade400),
              borderRadius: BorderRadius.circular(6),
            ),
            alignment: Alignment.center,
            child: Text('\$$bill',
                style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green.shade900)),
          ),
          const SizedBox(width: 12),
          Text('× $count',
              key: Key('change-suggest-$bill-count'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              formatMoney(bill * count.toDouble()),
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.grey.shade700),
            ),
          ),
        ],
      ),
    );
  }

  /// The part of the change below the smallest bill, handed back in coins.
  Widget _changeCoinsRow(double amount) {
    return Container(
      key: const Key('change-suggest-coins'),
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: Colors.grey.shade300),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 68,
            child: Icon(Icons.toll_outlined, color: Colors.amber.shade800),
          ),
          const SizedBox(width: 12),
          const Text('Monedas', style: TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(formatMoney(amount),
                key: const Key('change-suggest-coins-amount'),
                textAlign: TextAlign.end,
                style: TextStyle(color: Colors.grey.shade700)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cobro')),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<FormaPago>(
                    segments: const [
                      ButtonSegment(
                        value: FormaPago.efectivo,
                        label: Text('Efectivo'),
                        icon: Icon(Icons.payments),
                      ),
                      ButtonSegment(
                        value: FormaPago.transferencia,
                        label: Text('Transferencia'),
                        icon: Icon(Icons.account_balance),
                      ),
                    ],
                    showSelectedIcon: false,
                    selected: {_forma},
                    onSelectionChanged: (selection) => setState(() => _forma = selection.first),
                  ),
                  const SizedBox(height: 12),
                  if (_forma == FormaPago.transferencia) _buildTransfer() else _buildCash(),
                ],
              ),
            ),
          ),
          _buildFooter(),
        ],
      ),
    );
  }

  Widget _buildTransfer() {
    final text = _referenceController.text;
    final showError = text.trim().isNotEmpty && !isValidTransferReference(text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildReference(showError),
        const SizedBox(height: 12),
        TextField(
          key: const Key('payment-amount'),
          controller: _amountController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            labelText: 'Importe transferido',
            helperText: 'Debe ser igual al total a cobrar: ${formatMoney(widget.total)}',
            errorText: _amountCheck.message,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _confirm(),
        ),
      ],
    );
  }

  Widget _buildReference(bool showError) {
    return TextField(
      key: const Key('payment-reference'),
      controller: _referenceController,
      autofocus: true,
      textCapitalization: TextCapitalization.characters,
      decoration: InputDecoration(
        labelText: 'Código de referencia bancaria',
        helperText: 'Mínimo 4 caracteres: letras, números o guiones',
        errorText: showError ? 'Referencia no válida' : null,
        border: const OutlineInputBorder(),
      ),
      onChanged: (_) => setState(() {}),
      onSubmitted: (_) => _confirm(),
    );
  }

  Widget _buildCash() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Billetes recibidos', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
            TextButton.icon(
              onPressed: _clearAll,
              icon: const Icon(Icons.clear_all),
              label: const Text('Limpiar'),
            ),
          ],
        ),
        BillCountGrid(keyPrefix: 'bill', current: () => _cash, onChanged: _setCash),
        if (widget.recordChangeBills && _change.needsBills) ...[
          const Divider(height: 24),
          const Text('Vuelto entregado', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          BillCountGrid(keyPrefix: 'change', current: () => _vuelto, onChanged: _setVuelto),
        ],
      ],
    );
  }

  Widget _buildFooter() {
    final isCash = _forma == FormaPago.efectivo;
    final missing = _cash.missing(widget.total);
    final change = _change;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        boxShadow: [
          BoxShadow(color: Colors.grey.withOpacity(0.3), blurRadius: 4, offset: const Offset(0, -2)),
        ],
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _amountRow('Total a cobrar', widget.total, bold: true),
            if (isCash) ...[
              _amountRow('Recibido', _cash.received, valueKey: 'payment-received'),
              if (missing > 0)
                _amountRow('Falta', missing, color: Colors.red.shade700, bold: true, valueKey: 'payment-missing')
              else
                _amountRow('Cambio', _cash.change(widget.total),
                    color: Colors.green.shade700, bold: true, valueKey: 'payment-change'),
              if (change.needsChange) ...[
                _amountRow('Vuelto a entregar', change.required, valueKey: 'change-required'),
                if (widget.recordChangeBills) ...[
                  _amountRow('Vuelto registrado', change.registered, valueKey: 'change-registered'),
                  if (change.missing > 0)
                    _amountRow('Falta entregar', change.missing,
                        color: Colors.red.shade700, valueKey: 'change-difference')
                  else if (change.excess > 0)
                    _amountRow('Vuelto excede en', change.excess,
                        color: Colors.red.shade700, valueKey: 'change-difference'),
                ],
                if (change.remainder > 0)
                  _amountRow('Resto en monedas/no entregable', change.remainder,
                      color: Colors.grey.shade700, valueKey: 'change-remainder'),
              ],
            ],
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                key: const Key('payment-confirm'),
                onPressed: _canConfirm ? _confirm : null,
                icon: const Icon(Icons.check),
                label: const Text('CONFIRMAR COBRO'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.green,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _amountRow(String label, double value, {Color? color, bool bold = false, String? valueKey}) {
    final style = TextStyle(
      fontSize: bold ? 18 : 15,
      fontWeight: bold ? FontWeight.bold : FontWeight.normal,
      color: color,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(child: Text(label, style: style, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 8),
          Text(formatMoney(value), key: valueKey == null ? null : Key(valueKey), style: style),
        ],
      ),
    );
  }
}
