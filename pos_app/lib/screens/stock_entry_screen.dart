import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../providers/providers.dart';
import '../services/services.dart';
import '../utils/number_input.dart';
import '../widgets/inventory_form.dart';
import '../widgets/sync_feedback.dart';

/// Online stock entry ("Entrada de inventario") into the device's almacen.
class StockEntryScreen extends StatefulWidget {
  /// Overrides the device almacen (tests); defaults to the logged-in one.
  final String? almacenId;
  final InventoryService? service;

  const StockEntryScreen({super.key, this.almacenId, this.service});

  @override
  State<StockEntryScreen> createState() => _StockEntryScreenState();
}

class _StockEntryScreenState extends State<StockEntryScreen> {
  late final InventoryService _service = widget.service ?? InventoryService();
  final _quantity = TextEditingController();
  final _cost = TextEditingController();
  final _observation = TextEditingController();

  String? _productId;
  String? _error;
  bool _submitting = false;

  String? get _almacenId => widget.almacenId ?? context.read<AuthProvider>().almacenId;

  @override
  void dispose() {
    _quantity.dispose();
    _cost.dispose();
    _observation.dispose();
    super.dispose();
  }

  Future<void> _submit(List<Product> products) async {
    if (_submitting) return;
    final almacenId = _almacenId;
    final product = products.where((p) => p.id == _productId).firstOrNull;

    String? localError;
    final quantity = parseDecimalInput(_quantity.text);
    final cost = parseDecimalInput(_cost.text);
    if (almacenId == null) {
      localError = 'Seleccione el almacén del dispositivo.';
    } else if (product == null) {
      localError = 'Seleccione un producto.';
    } else if (cost != null && cost.isNaN) {
      localError = 'El costo unitario no es un número válido.';
    }
    if (localError != null) {
      setState(() => _error = localError);
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await _service.registerStockEntry(
        almacenId: almacenId!,
        product: product!,
        quantity: quantity ?? 0,
        unitCost: cost,
        observation: _observation.text,
      );
      if (!mounted) return;
      await context.read<ProductsProvider>().loadProducts();
      if (!mounted) return;
      final stock = result.newStock;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text([
          'Entrada registrada${stock != null ? '. Stock en almacén: ${_formatQty(stock)}' : ''}.',
          if (!result.catalogRefreshed) 'El catálogo se actualizará en la próxima sincronización.',
        ].join(' ')),
        backgroundColor: Colors.green,
      ));
      Navigator.of(context).maybePop(true);
    } on SessionExpiredException {
      if (mounted) showSessionExpiredSnackBar(context);
    } on InventoryException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo registrar la entrada: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final products = [...context.watch<ProductsProvider>().allProducts]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final selected = products.where((p) => p.id == _productId).firstOrNull;

    return Scaffold(
      appBar: AppBar(title: const Text('Entrada de inventario')),
      // Not lazy: every field (and the submit button) stays built while scrolling.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          const OnlineOnlyNotice(),
          DropdownButtonFormField<String>(
            key: const Key('entry-product'),
            value: _productId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Producto *'),
            items: [
              for (final product in products)
                DropdownMenuItem(
                  value: product.id,
                  child: Text('${product.name} (${product.code})', overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _submitting ? null : (value) => setState(() => _productId = value),
          ),
          if (selected != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, left: 4),
              child: Text(
                'Stock local: ${_formatQty(selected.stock)} ${selected.unidadMedida ?? ''}',
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('entry-quantity'),
            controller: _quantity,
            enabled: !_submitting,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Cantidad *'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('entry-cost'),
            controller: _cost,
            enabled: !_submitting,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Costo unitario (opcional)', prefixText: '\$ '),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('entry-observation'),
            controller: _observation,
            enabled: !_submitting,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Observación (opcional)'),
          ),
          const SizedBox(height: 16),
          if (_error != null) InventoryErrorBox(_error!),
          InventorySubmitButton(
            key: const Key('entry-submit'),
            label: 'Registrar entrada',
            busy: _submitting,
            onPressed: () => _submit(products),
          ),
        ],
        ),
      ),
    );
  }
}

String _formatQty(double value) =>
    value == value.roundToDouble() ? value.toStringAsFixed(0) : value.toStringAsFixed(2);
