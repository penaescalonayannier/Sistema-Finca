import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../database/database_service.dart';
import '../models/models.dart';
import '../utils/money.dart';
import '../widgets/cash_widgets.dart';
import '../widgets/inventory_summary.dart';

final _dateTime = DateFormat('dd/MM/yyyy HH:mm');

/// Closed cash sessions, newest first.
class CashHistoryScreen extends StatefulWidget {
  const CashHistoryScreen({super.key});

  @override
  State<CashHistoryScreen> createState() => _CashHistoryScreenState();
}

class _CashHistoryScreenState extends State<CashHistoryScreen> {
  late final Future<List<CashSession>> _sessions = DatabaseService().getClosedCashSessions();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cierres de caja')),
      body: FutureBuilder<List<CashSession>>(
        future: _sessions,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(child: Text('No se pudieron leer los cierres'));
          }
          final sessions = snapshot.data;
          if (sessions == null) return const Center(child: CircularProgressIndicator());
          if (sessions.isEmpty) return const Center(child: Text('Aún no hay cierres de caja'));
          return ListView.builder(
            padding: const EdgeInsets.all(8),
            itemCount: sessions.length,
            itemBuilder: (context, index) => _tile(sessions[index]),
          );
        },
      ),
    );
  }

  Widget _tile(CashSession session) {
    final difference = session.difference ?? 0;
    final squares = toCents(difference) == 0;
    return Card(
      child: ListTile(
        key: Key('caja-session-${session.id}'),
        leading: Icon(squares ? Icons.check_circle : Icons.error_outline,
            color: squares ? Colors.green : Colors.orange.shade800),
        title: Text(DateFormat('dd/MM/yyyy').format(session.openedAt)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(squares
                ? cashResultLabel(difference)
                : '${cashResultLabel(difference)} ${formatMoney(difference.abs())}'),
            if (session.handover != null)
              Text('Entregado ${formatMoney(session.handover!.total)} a ${session.handover!.recipient}'),
          ],
        ),
        trailing: Text(formatMoney(session.countedTotal ?? 0),
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => CashSessionDetailScreen(session: session)),
        ),
      ),
    );
  }
}

/// Snapshot of a closed cash session.
class CashSessionDetailScreen extends StatefulWidget {
  final CashSession session;

  const CashSessionDetailScreen({super.key, required this.session});

  @override
  State<CashSessionDetailScreen> createState() => _CashSessionDetailScreenState();
}

class _CashSessionDetailScreenState extends State<CashSessionDetailScreen> {
  late final Future<List<InventoryLine>?> _inventory =
      DatabaseService().getSessionInventory(widget.session.id);

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    return Scaffold(
      appBar: AppBar(title: const Text('Detalle del cierre')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Apertura: ${_dateTime.format(session.openedAt)} · ${session.openedBy}'),
            if (session.closedAt != null)
              Text('Cierre: ${_dateTime.format(session.closedAt!)} · ${session.closedBy ?? '-'}'),
            const SizedBox(height: 8),
            CashResultBanner(difference: session.difference ?? 0),
            const SizedBox(height: 8),
            CashSummaryCard(
              openingTotal: session.openingTotal,
              cashSales: session.cashSales ?? 0,
              transferSales: session.transferSales ?? 0,
              salesCount: session.salesCount ?? 0,
              expectedTotal: session.expectedTotal ?? 0,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: CashRow('Contado', formatMoney(session.countedTotal ?? 0),
                  valueKey: 'caja-detail-counted', bold: true),
            ),
            CashBreakdownTable(
              expectedBills: session.expectedBills ?? const {},
              expectedCoins: session.expectedCoins ?? 0,
              countedBills: session.countedBills ?? const {},
              countedCoins: session.countedCoins ?? 0,
            ),
            const SizedBox(height: 8),
            CashHandoverCard(session: session),
            if (session.notes != null) ...[
              const SizedBox(height: 8),
              const Text('Observación', style: TextStyle(fontWeight: FontWeight.bold)),
              Text(session.notes!, key: const Key('caja-detail-notes')),
            ],
            const SizedBox(height: 8),
            FutureBuilder<List<InventoryLine>?>(
              future: _inventory,
              builder: (context, snapshot) {
                if (snapshot.hasError) return const Text('No se pudo leer el inventario');
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                return InventoryMovementCard(session: session, lines: snapshot.data);
              },
            ),
          ],
        ),
      ),
    );
  }
}
