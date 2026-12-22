import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/providers.dart';
import '../utils/money.dart';
import '../widgets/bill_count_grid.dart';
import '../widgets/cash_widgets.dart';
import '../widgets/inventory_summary.dart';
import 'cash_close_screen.dart';
import 'cash_history_screen.dart';

/// Caja: opens the day with a counted balance, shows what the drawer must
/// contain and leads to the closing and the history.
class CashSessionScreen extends StatefulWidget {
  /// Leaves the screen once today's caja is open (used by the checkout).
  final bool popWhenOpened;

  const CashSessionScreen({super.key, this.popWhenOpened = false});

  @override
  State<CashSessionScreen> createState() => _CashSessionScreenState();
}

class _CashSessionScreenState extends State<CashSessionScreen> {
  CashCount _bills = const CashCount();
  final _coinsController = TextEditingController();
  bool _isSaving = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // The message of the last sale would cover the footer buttons.
      ScaffoldMessenger.of(context).clearSnackBars();
      _load();
    });
  }

  @override
  void dispose() {
    _coinsController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loadFailed = false);
    try {
      await context.read<CashSessionProvider>().refresh();
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  double? get _coins => parseCoins(_coinsController.text);

  double get _total => _bills.received + (_coins ?? 0);

  Future<void> _open() async {
    final coins = _coins;
    if (_isSaving || coins == null) return;
    setState(() => _isSaving = true);
    final caja = context.read<CashSessionProvider>();
    final user = context.read<AuthProvider>().user?.username ?? '-';
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Abrir caja'),
          content: Text(toCents(_total) == 0
              ? 'La caja se abrirá sin dinero (saldo inicial \$0.00). ¿Es correcto?'
              : 'La caja se abrirá con un saldo inicial de ${formatMoney(_total)}. ¿Es correcto?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('VOLVER')),
            ElevatedButton(
              key: const Key('caja-open-accept'),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('ABRIR'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      await caja.open(bills: _bills, coins: coins, user: user);
      if (!mounted) return;
      _bills = const CashCount();
      _coinsController.clear();
      if (widget.popWhenOpened) Navigator.pop(context);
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Caja'),
        actions: [
          IconButton(
            key: const Key('caja-history'),
            icon: const Icon(Icons.history),
            tooltip: 'Cierres anteriores',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const CashHistoryScreen()),
            ),
          ),
        ],
      ),
      body: _loadFailed
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No se pudo leer la caja'),
                  const SizedBox(height: 12),
                  ElevatedButton(onPressed: _load, child: const Text('Reintentar')),
                ],
              ),
            )
          : !caja.isLoaded
              ? const Center(child: CircularProgressIndicator())
              : caja.isOpen
                  ? _buildOpen(caja)
                  : _buildOpening(caja.catalog),
    );
  }

  Widget _buildOpening(List<Product> catalog) {
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Saldo inicial', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('Cuente el dinero con el que empieza el día.',
                    style: TextStyle(color: Colors.grey.shade700)),
                const SizedBox(height: 8),
                BillCountGrid(
                  keyPrefix: 'open',
                  current: () => _bills,
                  onChanged: (bills) => setState(() => _bills = bills),
                ),
                const SizedBox(height: 12),
                CoinsField(
                  fieldKey: const Key('caja-open-coins'),
                  controller: _coinsController,
                  onChanged: () => setState(() {}),
                ),
                const SizedBox(height: 16),
                HeldInventoryCard(products: catalog),
              ],
            ),
          ),
        ),
        _CajaFooter(
          children: [
            CashRow('Total inicial', formatMoney(_total), valueKey: 'caja-open-total', bold: true),
            const SizedBox(height: 8),
            ElevatedButton.icon(
              key: const Key('caja-open-confirm'),
              onPressed: _isSaving || _coins == null ? null : _open,
              icon: const Icon(Icons.lock_open),
              label: const Text('ABRIR CAJA'),
              style: _primaryStyle(Colors.green),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildOpen(CashSessionProvider caja) {
    final session = caja.session!;
    final expectation = caja.expectation!;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (caja.isStale)
                  Container(
                    key: const Key('caja-stale'),
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'Esta caja es de un día anterior. Ciérrela para poder abrir la de hoy.',
                      style: TextStyle(color: Colors.orange.shade900, fontWeight: FontWeight.bold),
                    ),
                  ),
                Text(
                  'Abierta el ${DateFormat('dd/MM/yyyy HH:mm').format(session.openedAt)} por ${session.openedBy}',
                  style: TextStyle(color: Colors.grey.shade700),
                ),
                const SizedBox(height: 8),
                CashSummaryCard(
                  openingTotal: expectation.openingTotal,
                  cashSales: expectation.cashSales,
                  transferSales: expectation.transferSales,
                  salesCount: expectation.salesCount,
                  expectedTotal: expectation.total,
                ),
                const SizedBox(height: 8),
                CashBreakdownTable(expectedBills: expectation.bills, expectedCoins: expectation.coins),
                const SizedBox(height: 8),
                InventoryMovementCard(session: session, lines: caja.inventory),
              ],
            ),
          ),
        ),
        _CajaFooter(
          children: [
            ElevatedButton.icon(
              key: const Key('caja-close-start'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const CashCloseScreen()),
              ),
              icon: const Icon(Icons.lock),
              label: const Text('CERRAR CAJA'),
              style: _primaryStyle(Colors.red.shade700),
            ),
          ],
        ),
      ],
    );
  }

  static ButtonStyle _primaryStyle(Color color) => ElevatedButton.styleFrom(
        backgroundColor: color,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 14),
      );
}

class _CajaFooter extends StatelessWidget {
  final List<Widget> children;

  const _CajaFooter({required this.children});

  @override
  Widget build(BuildContext context) {
    return Material(
      elevation: 8,
      color: Colors.white,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}
