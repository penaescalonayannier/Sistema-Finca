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
  bool _handsOver = false;
  CashCount _handoverBills = const CashCount();
  final _handoverCoinsController = TextEditingController();
  final _recipientController = TextEditingController();
  bool _isSaving = false;

  @override
  void dispose() {
    _coinsController.dispose();
    _notesController.dispose();
    _handoverCoinsController.dispose();
    _recipientController.dispose();
    super.dispose();
  }

  void _handOverAll(double coins) => setState(() {
        _handoverBills = _bills;
        _handoverCoinsController.text = toCents(coins) == 0 ? '' : coins.toStringAsFixed(2);
      });

  /// Cash given to another person, taken from the counted money.
  Widget _buildHandover(CashHandover? handover, String? problem, double coins, double remaining) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const Key('handover-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Entregar dinero a otra persona'),
              subtitle: const Text('Salida de caja: lo que no entregue queda para la próxima apertura.'),
              value: _handsOver,
              onChanged: (value) => setState(() => _handsOver = value),
            ),
            if (handover != null) ...[
              TextField(
                key: const Key('handover-recipient-input'),
                controller: _recipientController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Quién recibe'),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('handover-all'),
                onPressed: () => _handOverAll(coins),
                icon: const Icon(Icons.done_all),
                label: const Text('Entregar todo'),
              ),
              const SizedBox(height: 4),
              // Only the counted bills can be handed over.
              BillCountGrid(
                keyPrefix: 'handover',
                bills: [
                  for (final d in denominaciones)
                    if (_bills.countOf(d) > 0 || _handoverBills.countOf(d) > 0) d,
                ],
                current: () => _handoverBills,
                onChanged: (bills) => setState(() => _handoverBills = bills),
              ),
              const SizedBox(height: 8),
              CoinsField(
                fieldKey: const Key('handover-coins'),
                controller: _handoverCoinsController,
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: 8),
              CashRow('Se entrega', formatMoney(handover.total), valueKey: 'handover-total', bold: true),
              if (problem != null)
                Text(problem,
                    key: const Key('handover-problem'), style: TextStyle(color: Colors.red.shade700))
              else
                CashRow('Queda en caja', formatMoney(remaining),
                    valueKey: 'handover-remaining', bold: true, color: Colors.green.shade800),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _close(CashCheck check, CashHandover? handover, double remaining) async {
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
            '${handover == null ? '' : 'Se entrega a ${handover.recipient}: ${formatMoney(handover.total)}\n'}'
            'Queda en caja: ${formatMoney(remaining)}\n\n'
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
        handover: handover,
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
    final handoverCoins = parseCoins(_handoverCoinsController.text);
    final handover = _handsOver
        ? CashHandover(
            recipient: _recipientController.text.trim(),
            bills: _handoverBills.breakdown,
            coins: handoverCoins ?? 0,
          )
        : null;
    final handoverProblem = handover?.problem(countedBills: check.bills, countedCoins: check.coins);
    final handoverReady = handover == null || (handoverCoins != null && handoverProblem == null);
    final remaining = (toCents(check.counted) - toCents(handover?.total ?? 0)) / 100;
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
                  const SizedBox(height: 4),
                  Text('Cuéntelo todo, también lo que vaya a entregar.',
                      style: TextStyle(color: Colors.grey.shade700)),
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
                  _buildHandover(handover, handoverProblem, check.coins, remaining),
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
                      onPressed: _isSaving || coins == null || missingNotes || !handoverReady
                          ? null
                          : () => _close(check, handover, remaining),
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
