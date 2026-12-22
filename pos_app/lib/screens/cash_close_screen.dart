import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/providers.dart';
import '../utils/money.dart';
import '../widgets/bill_count_grid.dart';
import '../widgets/cash_widgets.dart';
import '../widgets/inventory_summary.dart';
import 'cash_history_screen.dart';

/// Closing of the caja: counts the drawer and compares it with the sales.
class CashCloseScreen extends StatefulWidget {
  const CashCloseScreen({super.key});

  @override
  State<CashCloseScreen> createState() => _CashCloseScreenState();
}

class _CashCloseScreenState extends State<CashCloseScreen> {
  CashCount _bills = const CashCount();
  final _coinsController = TextEditingController();
  final _notesController = TextEditingController();
  bool _isSaving = false;

  @override
  void dispose() {
    _coinsController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _close(CashCheck check) async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    final caja = context.read<CashSessionProvider>();
    final user = context.read<AuthProvider>().user?.username ?? '-';
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cerrar caja'),
          content: Text(
            'Contado: ${formatMoney(check.counted)}\n'
            'Debe haber: ${formatMoney(check.expectation.total)}\n'
            '${cashResultLabel(check.difference)}'
            '${check.squares ? '' : ' ${formatMoney(check.difference.abs())}'}\n\n'
            'Una vez cerrada no se puede modificar. ¿Desea continuar?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('VOLVER')),
            ElevatedButton(
              key: const Key('caja-close-accept'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('CERRAR CAJA'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final closed = await caja.close(
        bills: _bills,
        coins: check.coins,
        user: user,
        notes: _notesController.text,
      );
      if (!mounted) return;
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute<void>(builder: (_) => CashSessionDetailScreen(session: closed)),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final caja = context.watch<CashSessionProvider>();
    final expectation = caja.expectation;
    // Closed: this screen is being replaced by the detail.
    if (expectation == null) return const Scaffold();

    final coins = parseCoins(_coinsController.text);
    final check = CashCheck(expectation: expectation, bills: _bills.breakdown, coins: coins ?? 0);
    final missingNotes = !check.squares && _notesController.text.trim().isEmpty;

    return Scaffold(
      appBar: AppBar(title: const Text('Cierre de caja')),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Cuente el dinero que hay en la caja',
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  BillCountGrid(
                    keyPrefix: 'close',
                    current: () => _bills,
                    onChanged: (bills) => setState(() => _bills = bills),
                  ),
                  const SizedBox(height: 12),
                  CoinsField(
                    fieldKey: const Key('caja-close-coins'),
                    controller: _coinsController,
                    onChanged: () => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                  CashSummaryCard(
                    openingTotal: expectation.openingTotal,
                    cashSales: expectation.cashSales,
                    transferSales: expectation.transferSales,
                    salesCount: expectation.salesCount,
                    expectedTotal: expectation.total,
                  ),
                  const SizedBox(height: 8),
                  CashBreakdownTable(
                    expectedBills: expectation.bills,
                    expectedCoins: expectation.coins,
                    countedBills: check.bills,
                    countedCoins: check.coins,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('caja-close-notes'),
                    controller: _notesController,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: check.squares ? 'Observación (opcional)' : 'Observación (obligatoria)',
                      errorText: missingNotes ? 'Explique la diferencia para poder cerrar' : null,
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 12),
                  InventoryMovementCard(session: caja.session!, lines: caja.inventory),
                ],
              ),
            ),
          ),
          Material(
            elevation: 8,
            color: Colors.white,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CashRow('Contado', formatMoney(check.counted), valueKey: 'caja-counted-total', bold: true),
                    CashResultBanner(difference: check.difference),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      key: const Key('caja-close-confirm'),
                      onPressed: _isSaving || coins == null || missingNotes ? null : () => _close(check),
                      icon: const Icon(Icons.lock),
                      label: const Text('CERRAR CAJA'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
