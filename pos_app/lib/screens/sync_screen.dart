import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/providers.dart';
import '../database/database_service.dart';
import '../services/services.dart';
import '../widgets/sync_feedback.dart';

class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  final _db = DatabaseService();

  Map<String, dynamic>? _todayStats;
  List<Map<String, dynamic>> _productSummary = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() => _isLoading = true);

    try {
      final stats = await _db.getTodayStats();
      final products = await _db.getTodayProductSummary();
      setState(() {
        _todayStats = stats;
        _productSummary = products;
        _isLoading = false;
      });

      // Also refresh sync status
      if (mounted) context.read<SyncProvider>().checkStatus();
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _syncProducts() async {
    final sync = context.read<SyncProvider>();
    final products = context.read<ProductsProvider>();

    final count = await sync.syncProducts();

    if (mounted) {
      if (sync.error != null) {
        _showSyncError(sync);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$count productos sincronizados'),
            backgroundColor: Colors.green,
          ),
        );
        await products.loadProducts();
      }
    }
  }

  Future<void> _syncSales() async {
    final sync = context.read<SyncProvider>();

    final result = await sync.syncSales();

    if (!mounted) return;
    if (result == null) {
      _showSyncError(sync);
      await _loadStats();
      return;
    }
    if (result.hasErrors) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Sincronizadas ${result.syncedSales}/${result.totalSales} ventas. ${result.failedSales} fallaron.',
          ),
          backgroundColor: Colors.orange,
        ),
      );
    } else if (result.totalSales > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${result.syncedSales} ventas sincronizadas'),
          backgroundColor: Colors.green,
        ),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No hay ventas pendientes'),
        ),
      );
    }
    await _loadStats();
  }

  Future<void> _fullSync() async {
    final sync = context.read<SyncProvider>();
    final products = context.read<ProductsProvider>();

    // Show confirmation
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sincronización completa'),
        content: const Text(
          '¿Desea sincronizar ventas y actualizar el catálogo de productos?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCELAR'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green,
              foregroundColor: Colors.white,
            ),
            child: const Text('SINCRONIZAR'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final result = await sync.fullSync();

    if (!mounted) return;
    if (result == null) {
      _showSyncError(sync);
      await _loadStats();
      return;
    }
    await products.loadProducts();
    await _loadStats();
    if (!mounted) return;

    String message;
    Color color;

    if (result.hasErrors) {
      message =
          'Ventas: ${result.syncedSales}/${result.totalSales}. Productos: ${result.productsUpdated}. Errores: ${result.failedSales}';
      color = Colors.orange;
    } else {
      message =
          'Sincronización completada. Ventas: ${result.syncedSales}. Productos: ${result.productsUpdated}';
      color = Colors.green;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: color),
    );
  }

  /// The request failed: no sale was changed, all remain pending.
  void _showSyncError(SyncProvider sync) => showSyncErrorSnackBar(context, sync);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sincronización'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadStats,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _loadStats,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  // Connection status
                  Consumer<SyncProvider>(
                    builder: (context, sync, _) {
                      return Card(
                        child: ListTile(
                          leading: Icon(
                            sync.hasConnection ? Icons.wifi : Icons.wifi_off,
                            color:
                                sync.hasConnection ? Colors.green : Colors.red,
                            size: 32,
                          ),
                          title: Text(
                            sync.hasConnection
                                ? 'Conectado al servidor'
                                : 'Sin conexión al servidor',
                          ),
                          subtitle: Text(ApiService().baseUrl),
                          trailing: IconButton(
                            icon: const Icon(Icons.refresh),
                            onPressed: () => sync.checkConnection(),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 16),

                  // Today's stats
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Resumen del día',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Divider(),
                          _StatRow(
                            label: 'Ventas realizadas',
                            value: '${_todayStats?['salesCount'] ?? 0}',
                            icon: Icons.receipt,
                          ),
                          _StatRow(
                            label: 'Total vendido',
                            value:
                                '\$${(_todayStats?['totalAmount'] ?? 0.0).toStringAsFixed(2)}',
                            icon: Icons.attach_money,
                          ),
                          const Divider(),
                          Consumer<SyncProvider>(
                            builder: (context, sync, _) {
                              return _StatRow(
                                label: 'Pendientes de sincronizar (incl. con error)',
                                value: '${sync.pendingSales}',
                                icon: Icons.cloud_upload,
                                valueColor: sync.pendingSales > 0
                                    ? Colors.orange
                                    : Colors.green,
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Product breakdown
                  if (_productSummary.isNotEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.inventory_2, color: Colors.green),
                                SizedBox(width: 8),
                                Text(
                                  'Productos vendidos',
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                            const Divider(),
                            ..._productSummary.map((item) {
                              final name = item['product_name'] ?? '';
                              final unit = item['unidad_medida'] ?? 'UN';
                              final qty = (item['total_quantity'] ?? 0.0) as num;
                              final amount = (item['total_amount'] ?? 0.0) as num;
                              return Padding(
                                padding: const EdgeInsets.symmetric(vertical: 4),
                                child: Row(
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: Text(
                                        name,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Expanded(
                                      flex: 2,
                                      child: Text(
                                        '${qty.toStringAsFixed(qty.truncateToDouble() == qty ? 0 : 2)} $unit',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                        textAlign: TextAlign.right,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    SizedBox(
                                      width: 80,
                                      child: Text(
                                        '\$${amount.toStringAsFixed(2)}',
                                        style: TextStyle(
                                          color: Colors.green.shade700,
                                        ),
                                        textAlign: TextAlign.right,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 24),

                  // Sync actions
                  const Text(
                    'Acciones',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Full sync button
                  Consumer<SyncProvider>(
                    builder: (context, sync, _) {
                      return ElevatedButton.icon(
                        onPressed: sync.isSyncing || !sync.hasConnection
                            ? null
                            : _fullSync,
                        icon: sync.isSyncing
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.sync),
                        label: const Text('SINCRONIZACIÓN COMPLETA'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.all(16),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),

                  // Individual sync buttons
                  Row(
                    children: [
                      Expanded(
                        child: Consumer<SyncProvider>(
                          builder: (context, sync, _) {
                            return OutlinedButton.icon(
                              onPressed: sync.isSyncing || !sync.hasConnection
                                  ? null
                                  : _syncSales,
                              icon: const Icon(Icons.cloud_upload),
                              label: const Text('Subir ventas'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.all(16),
                              ),
                            );
                          },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Consumer<SyncProvider>(
                          builder: (context, sync, _) {
                            return OutlinedButton.icon(
                              onPressed: sync.isSyncing || !sync.hasConnection
                                  ? null
                                  : _syncProducts,
                              icon: const Icon(Icons.cloud_download),
                              label: const Text('Bajar productos'),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.all(16),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  // Last sync result
                  Consumer<SyncProvider>(
                    builder: (context, sync, _) {
                      if (sync.lastResult == null) {
                        return const SizedBox.shrink();
                      }

                      final result = sync.lastResult!;
                      return Card(
                        color: result.hasErrors
                            ? Colors.orange.shade50
                            : Colors.green.shade50,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    result.hasErrors
                                        ? Icons.warning
                                        : Icons.check_circle,
                                    color: result.hasErrors
                                        ? Colors.orange
                                        : Colors.green,
                                  ),
                                  const SizedBox(width: 8),
                                  const Text(
                                    'Última sincronización',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(),
                              Text(
                                'Fecha: ${_formatDate(result.syncDate)}',
                              ),
                              Text(
                                'Ventas sincronizadas: ${result.syncedSales}/${result.totalSales}',
                              ),
                              if (result.productsUpdated > 0)
                                Text(
                                  'Productos actualizados: ${result.productsUpdated}',
                                ),
                              if (result.hasErrors) ...[
                                const SizedBox(height: 8),
                                Text(
                                  'Errores: ${result.failedSales}',
                                  style: const TextStyle(color: Colors.red),
                                ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
    );
  }

  String _formatDate(DateTime date) {
    return '${date.day}/${date.month}/${date.year} ${date.hour}:${date.minute.toString().padLeft(2, '0')}';
  }
}

class _StatRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color? valueColor;

  const _StatRow({
    required this.label,
    required this.value,
    required this.icon,
    this.valueColor,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, color: Colors.grey, size: 20),
          const SizedBox(width: 12),
          Expanded(child: Text(label)),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}
