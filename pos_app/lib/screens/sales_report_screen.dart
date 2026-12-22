import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../database/database_service.dart';
import '../models/models.dart';

/// Local (offline) sales report for a range of days. Defaults to today.
class SalesReportScreen extends StatefulWidget {
  const SalesReportScreen({super.key});

  @override
  State<SalesReportScreen> createState() => _SalesReportScreenState();
}

enum _QuickRange { hoy, ayer, ultimos7, esteMes }

class _SalesReportScreenState extends State<SalesReportScreen> {
  final _db = DatabaseService();
  static final _dayFormat = DateFormat('dd/MM/yyyy');
  static final _dateTimeFormat = DateFormat('dd/MM/yyyy HH:mm');

  DayRange _range = DayRange.today();
  bool _isLoading = true;
  String? _error;
  SalesSummary? _summary;
  List<DestinoTotal> _destinos = [];
  List<PaymentMethodTotal> _payments = [];
  List<Map<String, dynamic>> _products = [];
  List<SalesReportEntry> _sales = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final range = _range;
      final summary = await _db.getSalesSummary(range);
      final destinos = await _db.getDestinoTotals(range);
      final payments = await _db.getPaymentMethodTotals(range);
      final products = await _db.getProductSummary(range);
      final sales = await _db.getSalesReport(range);
      if (!mounted || range != _range) return;
      setState(() {
        _summary = summary;
        _destinos = destinos;
        _payments = payments;
        _products = products;
        _sales = sales;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });
    }
  }

  void _setRange(DayRange range) {
    if (range == _range) return;
    setState(() => _range = range);
    _load();
  }

  DayRange _quickRange(_QuickRange quick) {
    final today = DateTime.now();
    switch (quick) {
      case _QuickRange.hoy:
        return DayRange(today, today);
      case _QuickRange.ayer:
        final yesterday = DateTime(today.year, today.month, today.day - 1);
        return DayRange(yesterday, yesterday);
      case _QuickRange.ultimos7:
        return DayRange(DateTime(today.year, today.month, today.day - 6), today);
      case _QuickRange.esteMes:
        return DayRange(DateTime(today.year, today.month, 1), today);
    }
  }

  String _quickLabel(_QuickRange quick) {
    switch (quick) {
      case _QuickRange.hoy:
        return 'Hoy';
      case _QuickRange.ayer:
        return 'Ayer';
      case _QuickRange.ultimos7:
        return 'Últimos 7 días';
      case _QuickRange.esteMes:
        return 'Este mes';
    }
  }

  /// "Hoy", "Ayer", ... when the range matches a quick option, else the dates.
  String get _rangeTitle {
    for (final quick in _QuickRange.values) {
      if (_quickRange(quick) == _range) return _quickLabel(quick);
    }
    return _range.isSingleDay ? _dayFormat.format(_range.from) : 'Rango personalizado';
  }

  String get _rangeDates => _range.isSingleDay
      ? _dayFormat.format(_range.from)
      : '${_dayFormat.format(_range.from)} – ${_dayFormat.format(_range.to)}';

  Future<void> _pickRange() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: today,
      initialDateRange: DateTimeRange(
        start: _range.from.isAfter(today) ? today : _range.from,
        end: _range.to.isAfter(today) ? today : _range.to,
      ),
      helpText: 'Seleccione el período',
      saveText: 'APLICAR',
    );
    if (picked != null) _setRange(DayRange(picked.start, picked.end));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reporte de ventas'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar',
            onPressed: _isLoading ? null : _load,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(12),
          children: [
            _RangeHeader(
              title: _rangeTitle,
              dates: _rangeDates,
              onTap: _pickRange,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: _QuickRange.values.map((quick) {
                return ChoiceChip(
                  label: Text(_quickLabel(quick)),
                  selected: _quickRange(quick) == _range,
                  onSelected: (_) => _setRange(_quickRange(quick)),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            ..._buildContent(),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildContent() {
    if (_isLoading) {
      return const [
        Padding(
          padding: EdgeInsets.all(48),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_error != null) {
      return [
        Padding(
          padding: const EdgeInsets.all(32),
          child: Text('Error: $_error', textAlign: TextAlign.center),
        ),
      ];
    }
    final summary = _summary!;
    if (summary.salesCount == 0) {
      return const [_EmptyState()];
    }

    final utility = summary.utility;
    final margin = summary.marginPercent;

    return [
      _Section(
        title: 'Resumen',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'Ventas',
                    value: '${summary.salesCount}',
                    color: Colors.blue,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'Venta',
                    value: _money(summary.totalAmount),
                    color: Colors.green,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'Pendientes de sincronizar',
                    value: '${summary.unsyncedCount}',
                    color: summary.unsyncedCount > 0 ? Colors.orange : Colors.grey,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _StatTile(
                    label: 'Costo',
                    value: summary.hasCost ? _money(summary.costAmount) : _noValue,
                    color: Colors.brown,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'Utilidad',
                    value: utility != null ? _money(utility) : _noValue,
                    color: utility != null && utility < 0 ? Colors.red : Colors.teal,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _StatTile(
                    label: 'Margen',
                    value: _percent(margin),
                    color: margin != null && margin < 0 ? Colors.red : Colors.indigo,
                  ),
                ),
              ],
            ),
            if (summary.uncostedProducts > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 16, color: Colors.orange.shade700),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${summary.uncostedProducts} producto(s) sin precio de costo',
                        style: TextStyle(fontSize: 12, color: Colors.orange.shade800),
                      ),
                    ),
                  ],
                ),
              ),
            if (summary.hasCost)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Costo, utilidad y margen se calculan solo sobre las ventas con precio de costo.',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                ),
              ),
          ],
        ),
      ),
      _Section(
        title: 'Por destino',
        child: Column(
          children: _destinos.map((d) {
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.local_shipping, color: Colors.green),
              title: Text(d.destino.label),
              subtitle: Text('${d.salesCount} venta(s)'),
              trailing: Text(
                _money(d.totalAmount),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            );
          }).toList(),
        ),
      ),
      _Section(
        title: 'Por forma de pago',
        child: Column(
          children: _payments.map((p) {
            return ListTile(
              key: Key('payment-total-${p.formaPago?.name ?? 'none'}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(_paymentIcon(p.formaPago), color: Colors.green),
              title: Text(p.label),
              subtitle: Text('${p.salesCount} venta(s)'),
              trailing: Text(
                _money(p.totalAmount),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            );
          }).toList(),
        ),
      ),
      _Section(
        title: 'Productos vendidos',
        child: Column(
          children: _products.map((p) {
            final quantity = (p['total_quantity'] as num? ?? 0).toDouble();
            final amount = (p['total_amount'] as num? ?? 0).toDouble();
            final unit = p['unidad_medida'] as String? ?? 'UN';
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(p['product_name'] as String? ?? ''),
              subtitle: Text('${_formatQty(quantity)} $unit\n${_productCostLine(p, amount)}'),
              isThreeLine: true,
              trailing: Text(
                _money(amount),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            );
          }).toList(),
        ),
      ),
      _Section(
        title: 'Detalle de ventas',
        child: Column(
          children: _sales
              .map((entry) => _SaleTile(entry: entry, dateFormat: _dateTimeFormat))
              .toList(),
        ),
      ),
    ];
  }
}

String _money(double value) => '\$${value.toStringAsFixed(2)}';

/// Shown instead of a cost figure that cannot be computed.
const String _noValue = '—';

String _percent(double? value) =>
    value == null || !value.isFinite ? _noValue : '${value.toStringAsFixed(1)}%';

/// "Venta · Costo · Utilidad" of a product row; cost and utility only over the
/// lines with cost, and a note when some lines have none.
String _productCostLine(Map<String, dynamic> row, double amount) {
  final cost = row['total_cost'] as num?;
  final uncosted = (row['uncosted_lines'] as num? ?? 0).toInt();
  if (cost == null) return 'Venta ${_money(amount)} · Sin precio de costo';
  final costedAmount = (row['costed_amount'] as num? ?? 0).toDouble();
  final line = 'Venta ${_money(amount)} · Costo ${_money(cost.toDouble())} · '
      'Utilidad ${_money(costedAmount - cost.toDouble())}';
  return uncosted > 0 ? '$line · $uncosted línea(s) sin costo' : line;
}

IconData _paymentIcon(FormaPago? forma) => switch (forma) {
      FormaPago.efectivo => Icons.payments,
      FormaPago.transferencia => Icons.account_balance,
      null => Icons.remove_circle_outline,
    };

/// "Transferencia · Ref. X" or "Efectivo · Recibido $a · Cambio $b". The cobro
/// covers the whole checkout, so a split checkout also shows the cobro total.
String _paymentLine(Cobro cobro, double saleTotal) {
  final line = switch (cobro.formaPago) {
    FormaPago.transferencia => 'Transferencia · Ref. ${cobro.referencia ?? ''}',
    FormaPago.efectivo => 'Efectivo · Recibido ${_money(cobro.recibido ?? 0)} · '
        'Cambio ${_money(cobro.cambio ?? 0)}${_changeBills(cobro.desgloseVuelto)}',
  };
  return (cobro.total - saleTotal).abs() < 0.005 ? line : '$line · Cobro total ${_money(cobro.total)}';
}

/// " (1×20, 2×5)" with the bills handed back as change, largest first.
String _changeBills(Map<int, int>? bills) {
  if (bills == null || bills.isEmpty) return '';
  final keys = bills.keys.toList()..sort((a, b) => b.compareTo(a));
  return ' (${keys.map((d) => '${bills[d]}×$d').join(', ')})';
}

String _formatQty(double value) =>
    value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(2);

class _RangeHeader extends StatelessWidget {
  final String title;
  final String dates;
  final VoidCallback onTap;

  const _RangeHeader({required this.title, required this.dates, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        leading: const Icon(Icons.date_range, color: Colors.green, size: 32),
        title: Text(
          title,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        subtitle: Text(dates),
        trailing: const Icon(Icons.edit_calendar),
        onTap: onTap,
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final Widget child;

  const _Section({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatTile({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}

class _SaleTile extends StatelessWidget {
  final SalesReportEntry entry;
  final DateFormat dateFormat;

  const _SaleTile({required this.entry, required this.dateFormat});

  @override
  Widget build(BuildContext context) {
    final sale = entry.sale;
    final workers = entry.workers;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      color: Colors.grey.shade50,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${dateFormat.format(sale.createdAt)} · ${sale.destino.label}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                _SyncStatusChip(status: sale.syncStatus),
              ],
            ),
            if (workers.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    const Icon(Icons.person, size: 16, color: Colors.grey),
                    const SizedBox(width: 4),
                    Expanded(child: Text(workers.join(', '))),
                  ],
                ),
              ),
            if (sale.cobro != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Icon(_paymentIcon(sale.cobro!.formaPago), size: 16, color: Colors.grey),
                    const SizedBox(width: 4),
                    Expanded(child: Text(_paymentLine(sale.cobro!, sale.total))),
                  ],
                ),
              ),
            const Divider(height: 12),
            ...sale.items.map((item) {
              final worker = workers.length > 1 ? entry.workerNameFor(item) : null;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${item.productName}: ${_formatQty(item.quantity)} '
                        '${item.unidadMedida ?? 'UN'} x ${_money(item.price)}'
                        '${worker != null ? ' ($worker)' : ''}',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    Text(_money(item.total), style: const TextStyle(fontSize: 13)),
                  ],
                ),
              );
            }),
            const Divider(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('TOTAL', style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                  _money(sale.total),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.green.shade700,
                  ),
                ),
              ],
            ),
            if (sale.syncStatus == SyncStatus.error && sale.syncError != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  sale.syncError!,
                  style: TextStyle(color: Colors.red.shade700, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SyncStatusChip extends StatelessWidget {
  final SyncStatus status;

  const _SyncStatusChip({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (status) {
      SyncStatus.synced => ('Sincronizada', Colors.green, Icons.cloud_done),
      SyncStatus.pending => ('Pendiente', Colors.orange, Icons.cloud_upload),
      SyncStatus.error => ('Error', Colors.red, Icons.error),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(fontSize: 12, color: color)),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(Icons.receipt_long, size: 64, color: Colors.grey),
          SizedBox(height: 12),
          Text(
            'Sin ventas en el período',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          SizedBox(height: 4),
          Text(
            'Cambie el rango de fechas para ver otras ventas.',
            style: TextStyle(color: Colors.grey),
          ),
        ],
      ),
    );
  }
}
