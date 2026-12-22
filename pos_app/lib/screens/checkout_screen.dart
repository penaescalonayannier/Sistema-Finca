import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../database/database_service.dart';
import '../models/models.dart';
import '../providers/providers.dart';
import '../widgets/cash_gate.dart';
import 'payment_screen.dart';

class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {
  List<Trabajador> _trabajadores = [];
  bool _isLoading = true;
  bool _isSaving = false;

  /// True from the tap until the sale ends or is abandoned, so a double tap
  /// never opens the gate or the payment twice.
  bool _isCompleting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadTrabajadores();
  }

  Future<void> _loadTrabajadores() async {
    // Workers are cached locally with the catalog, so offline sales work.
    try {
      final trabajadores = await DatabaseService().getTrabajadores();
      if (!mounted) return;
      setState(() {
        _trabajadores = trabajadores;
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

  Future<void> _completeSale() async {
    if (_isCompleting) return;
    _isCompleting = true;
    try {
      await _runCompleteSale();
    } finally {
      _isCompleting = false;
    }
  }

  Future<void> _runCompleteSale() async {
    final cart = context.read<CartProvider>();
    final sync = context.read<SyncProvider>();
    final caja = context.read<CashSessionProvider>();

    // For Trabajadores destino, verify all items have worker assigned
    if (cart.destino == DestinoSalida.trabajadores) {
      final unassigned = cart.items.where((i) => i.trabajadorId == null).length;
      if (unassigned > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$unassigned producto(s) sin trabajador asignado'),
            backgroundColor: Colors.orange,
          ),
        );
        return;
      }
    }

    // Nothing is sold without today's caja, whatever the destino.
    final cajaReady = await ensureCashSessionToday(context);
    if (!cajaReady || !mounted) return;

    // Población sales are paid at checkout: one cobro for the whole cart.
    Cobro? cobro;
    if (cart.destino == DestinoSalida.poblacion) {
      cobro = await Navigator.push<Cobro>(
        context,
        MaterialPageRoute(builder: (_) => PaymentScreen(
            total: cart.total,
            drawer: caja.expectation?.availableBills,
          ),
        ),
      );
      if (cobro == null || !mounted) return;
    }

    setState(() => _isSaving = true);
    try {
      await cart.checkout(cobro: cobro);
      await caja.refresh();
      await sync.checkStatus();

      if (mounted) {
        Navigator.pop(context, true); // Return success
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Salida registrada correctamente'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  void _assignWorkerToItem(int index, Trabajador? trabajador) {
    final cart = context.read<CartProvider>();
    cart.updateItemTrabajador(index, trabajador?.id);
  }

  void _assignWorkerToAll(Trabajador trabajador) {
    final cart = context.read<CartProvider>();
    for (int i = 0; i < cart.items.length; i++) {
      cart.updateItemTrabajador(i, trabajador.id);
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('${trabajador.nombre} asignado a todos los productos'),
        duration: const Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartProvider>();
    final needsWorker = cart.destino == DestinoSalida.trabajadores;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Completar Salida'),
        actions: [
          if (needsWorker && _trabajadores.isNotEmpty)
            PopupMenuButton<Trabajador>(
              icon: const Icon(Icons.group_add),
              tooltip: 'Asignar a todos',
              onSelected: _assignWorkerToAll,
              itemBuilder: (context) => _trabajadores
                  .map((t) => PopupMenuItem(
                        value: t,
                        child: Text(t.nombre),
                      ))
                  .toList(),
            ),
        ],
      ),
      body: Column(
        children: [
          // Destino info
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.green.shade50,
            child: Row(
              children: [
                const Icon(Icons.local_shipping, color: Colors.green),
                const SizedBox(width: 8),
                Text(
                  'Destino: ${cart.destino.label}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                Text(
                  '${cart.itemCount} productos',
                  style: TextStyle(color: Colors.grey.shade600),
                ),
              ],
            ),
          ),

          // Items list
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text('Error: $_error'))
                    : needsWorker && _trabajadores.isEmpty
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'No hay trabajadores descargados. Descargue el catálogo con conexión.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : ListView.builder(
                        itemCount: cart.items.length,
                        itemBuilder: (context, index) {
                          final item = cart.items[index];
                          return _CheckoutItemTile(
                            item: item,
                            index: index,
                            trabajadores: _trabajadores,
                            needsWorker: needsWorker,
                            onWorkerChanged: (t) => _assignWorkerToItem(index, t),
                          );
                        },
                      ),
          ),

          // Footer
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 4,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: SafeArea(
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('TOTAL:', style: TextStyle(fontSize: 18)),
                      Text(
                        '\$${cart.total.toStringAsFixed(2)}',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          color: Colors.green.shade700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isSaving || cart.isEmpty ? null : _completeSale,
                      icon: _isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.check),
                      label: Text(_isSaving ? 'GUARDANDO...' : 'CONFIRMAR SALIDA'),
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
          ),
        ],
      ),
    );
  }
}

class _CheckoutItemTile extends StatelessWidget {
  final CartItem item;
  final int index;
  final List<Trabajador> trabajadores;
  final bool needsWorker;
  final Function(Trabajador?) onWorkerChanged;

  const _CheckoutItemTile({
    required this.item,
    required this.index,
    required this.trabajadores,
    required this.needsWorker,
    required this.onWorkerChanged,
  });

  @override
  Widget build(BuildContext context) {
    final selectedWorker = item.trabajadorId != null
        ? trabajadores.where((t) => t.id == item.trabajadorId).firstOrNull
        : null;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Product info
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.product.name,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '${item.quantity} ${item.product.unidadMedida ?? 'UN'} x \$${item.price.toStringAsFixed(2)}',
                        style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                Text(
                  '\$${item.total.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ],
            ),

            // Worker selector (only for Trabajadores destino)
            if (needsWorker) ...[
              const Divider(height: 16),
              Row(
                children: [
                  Icon(
                    item.trabajadorId != null ? Icons.person : Icons.person_outline,
                    size: 20,
                    color: item.trabajadorId != null ? Colors.green : Colors.orange,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<Trabajador>(
                      value: selectedWorker,
                      decoration: InputDecoration(
                        labelText: 'Trabajador',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        filled: item.trabajadorId == null,
                        fillColor: item.trabajadorId == null ? Colors.orange.shade50 : null,
                      ),
                      items: trabajadores
                          .map((t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.nombre, overflow: TextOverflow.ellipsis),
                              ))
                          .toList(),
                      onChanged: onWorkerChanged,
                      hint: const Text('Seleccione...'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
