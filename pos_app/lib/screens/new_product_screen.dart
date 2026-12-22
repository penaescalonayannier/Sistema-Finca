import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../providers/providers.dart';
import '../services/services.dart';
import '../utils/number_input.dart';
import '../widgets/inventory_form.dart';
import '../widgets/sync_feedback.dart';

/// Online product creation ("Nuevo producto"): the product is created and made
/// sellable in the device's almacen, optionally with an initial quantity.
class NewProductScreen extends StatefulWidget {
  /// Override the device almacen and its finca (tests); default to the logged-in ones.
  final String? almacenId;
  final String? fincaId;
  final InventoryService? service;

  const NewProductScreen({super.key, this.almacenId, this.fincaId, this.service});

  @override
  State<NewProductScreen> createState() => _NewProductScreenState();
}

class _NewProductScreenState extends State<NewProductScreen> {
  late final InventoryService _service = widget.service ?? InventoryService();
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _price = TextEditingController();
  final _priceTrabajador = TextEditingController();
  final _priceComedor = TextEditingController();
  final _cost = TextEditingController();
  final _initialQuantity = TextEditingController();

  /// Server ids already created; kept across retries.
  final _progress = NewProductProgress();
  String _unidad = 'UND';
  String? _error;
  bool _submitting = false;

  @override
  void dispose() {
    for (final controller in [
      _code, _name, _price, _priceTrabajador, _priceComedor, _cost, _initialQuantity,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Product data can no longer change once the product exists on the server.
  bool get _productLocked => _submitting || _progress.productCreated;

  Future<void> _submit() async {
    if (_submitting) return;
    final almacenId = widget.almacenId ?? context.read<AuthProvider>().almacenId;
    final fincaId = widget.fincaId ?? context.read<AuthProvider>().almacenFincaId;
    final cost = parseDecimalInput(_cost.text);
    final initialQuantity = parseDecimalInput(_initialQuantity.text);

    String? localError;
    if (almacenId == null || fincaId == null) {
      localError = 'Seleccione el almacén del dispositivo.';
    } else if (cost != null && cost.isNaN) {
      localError = 'El precio de costo no es un número válido.';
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
      final result = await _service.createProduct(
        almacenId: almacenId!,
        fincaId: fincaId!,
        draft: NewProduct(
          code: _code.text,
          name: _name.text,
          unidadMedida: _unidad,
          price: parseDecimalInput(_price.text) ?? 0,
          priceTrabajador: parseDecimalInput(_priceTrabajador.text) ?? 0,
          priceComedor: parseDecimalInput(_priceComedor.text) ?? 0,
          precioCosto: cost,
        ),
        progress: _progress,
        initialQuantity: initialQuantity,
      );
      if (!mounted) return;
      await context.read<ProductsProvider>().loadProducts();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text([
          'Producto "${_name.text.trim()}" creado y disponible en el almacén.',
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
      if (mounted) setState(() => _error = 'No se pudo crear el producto: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _field(String key, TextEditingController controller, String label,
      {bool number = false, bool locked = false, String? prefix}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: Key(key),
        controller: controller,
        enabled: !locked,
        keyboardType: number ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
        decoration: InputDecoration(labelText: label, prefixText: prefix),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final locked = _productLocked;
    return Scaffold(
      appBar: AppBar(title: const Text('Nuevo producto')),
      // Not lazy: every field (and the submit button) stays built while scrolling.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          const OnlineOnlyNotice(),
          if (_progress.productCreated && !_progress.isComplete)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                'El producto ya existe en el servidor. Reintente para terminar de asignarlo al almacén.',
                style: TextStyle(color: Colors.orange.shade800),
              ),
            ),
          _field('product-code', _code, 'Código *', locked: locked),
          _field('product-name', _name, 'Nombre *', locked: locked),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              key: const Key('product-unidad'),
              value: _unidad,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Unidad de medida *'),
              items: [
                for (final (value, label) in unidadesMedida)
                  DropdownMenuItem(value: value, child: Text('$label ($value)')),
              ],
              onChanged: locked ? null : (value) => setState(() => _unidad = value ?? 'UND'),
            ),
          ),
          _field('product-price', _price, 'Precio de venta *', number: true, locked: locked, prefix: '\$ '),
          _field('product-price-trabajador', _priceTrabajador, 'Precio trabajador *',
              number: true, locked: locked, prefix: '\$ '),
          _field('product-price-comedor', _priceComedor, 'Precio comedor *',
              number: true, locked: locked, prefix: '\$ '),
          _field('product-cost', _cost, 'Precio de costo (opcional)', number: true, locked: locked, prefix: '\$ '),
          _field('product-initial-quantity', _initialQuantity, 'Cantidad inicial en el almacén (opcional)',
              number: true, locked: _submitting || _progress.initialStockRegistered),
          if (_error != null) InventoryErrorBox(_error!),
          InventorySubmitButton(
            key: const Key('product-submit'),
            label: _progress.productCreated ? 'Reintentar' : 'Crear producto',
            busy: _submitting,
            onPressed: _submit,
          ),
        ],
        ),
      ),
    );
  }
}
