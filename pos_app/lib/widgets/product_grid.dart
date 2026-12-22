import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../database/database_service.dart';
import '../models/models.dart';
import '../providers/providers.dart';
import '../utils/quantity.dart';
import 'cash_gate.dart';

class ProductGrid extends StatelessWidget {
  final List<Product> products;

  const ProductGrid({super.key, required this.products});

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    int crossAxisCount = 2;
    if (width > 1200) {
      crossAxisCount = 6;
    } else if (width > 900) {
      crossAxisCount = 5;
    } else if (width > 600) {
      crossAxisCount = 4;
    } else if (width > 400) {
      crossAxisCount = 3;
    }

    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossAxisCount,
        childAspectRatio: 1.1,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
      ),
      itemCount: products.length,
      itemBuilder: (context, index) {
        return ProductCard(product: products[index]);
      },
    );
  }
}

class ProductCard extends StatelessWidget {
  final Product product;

  const ProductCard({super.key, required this.product});

  void _showAddDialog(BuildContext context) async {
    // The caja may have become yesterday's while the products were on screen.
    if (!context.read<CashSessionProvider>().isOpenToday) {
      await ensureCashSessionToday(context);
      return;
    }
    final cart = context.read<CartProvider>();
    final needsWorker = cart.destino == DestinoSalida.trabajadores;

    final available = cart.availableFor(product);
    if (available <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Todo el stock de ${product.name} ya está en el carrito'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (context) => _AddProductDialog(
        product: product,
        currentPrice: product.getPriceForDestino(cart.destino),
        needsWorker: needsWorker,
        available: available,
      ),
    );

    if (result != null && context.mounted) {
      final quantity = result['quantity'] as double;
      final trabajadorId = result['trabajadorId'] as String?;

      final added = cart.addProductWithWorker(product, quantity: quantity, trabajadorId: trabajadorId);
      if (!added) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(cart.canSell()
                ? 'Stock insuficiente de ${product.name}'
                : 'Abra la caja para comenzar a vender'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${product.name} x$quantity agregado'),
          duration: const Duration(milliseconds: 800),
          behavior: SnackBarBehavior.floating,
          width: 250,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartProvider>();
    final currentPrice = product.getPriceForDestino(cart.destino);
    final hasStock = product.stock > 0;

    return Card(
      elevation: 1,
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: hasStock ? () => _showAddDialog(context) : null,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: hasStock ? null : Border.all(color: Colors.red.shade200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  product.name,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                    color: hasStock ? Colors.black87 : Colors.grey,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                  color: hasStock ? Colors.green.shade50 : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '${formatQuantity(product.stock)} ${product.unidadMedida ?? 'UN'}',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w500,
                    color: hasStock ? Colors.green.shade700 : Colors.red,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '\$${currentPrice.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: hasStock ? Colors.green.shade700 : Colors.grey,
                      ),
                    ),
                  ),
                  if (hasStock)
                    const Icon(Icons.add_circle, color: Colors.green, size: 22)
                  else
                    Icon(Icons.block, color: Colors.red.shade300, size: 18),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddProductDialog extends StatefulWidget {
  final Product product;
  final double currentPrice;
  final bool needsWorker;

  /// Stock left for this product after the quantities already in the cart.
  final double available;

  const _AddProductDialog({
    required this.product,
    required this.currentPrice,
    required this.needsWorker,
    required this.available,
  });

  @override
  State<_AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<_AddProductDialog> {
  final _qtyController = TextEditingController(text: '1');
  List<Trabajador> _trabajadores = [];
  Trabajador? _selectedTrabajador;
  bool _isLoading = false;
  String? _qtyError;

  @override
  void initState() {
    super.initState();
    if (widget.needsWorker) {
      _loadTrabajadores();
    }
  }

  @override
  void dispose() {
    _qtyController.dispose();
    super.dispose();
  }

  Future<void> _loadTrabajadores() async {
    setState(() => _isLoading = true);
    // Workers are cached locally with the catalog, so this works offline.
    try {
      final trabajadores = await DatabaseService().getTrabajadores();
      if (!mounted) return;
      setState(() {
        _trabajadores = trabajadores;
        _isLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _submit() {
    final qty = double.tryParse(_qtyController.text.replaceAll(',', '.'));
    if (qty == null || qty <= 0) {
      setState(() => _qtyError = 'Cantidad inválida');
      return;
    }
    if (qty > widget.available + 1e-9) {
      setState(() => _qtyError =
          'Máximo disponible: ${formatQuantity(widget.available)} ${widget.product.unidadMedida ?? 'UN'}');
      return;
    }

    if (widget.needsWorker && _selectedTrabajador == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Seleccione un trabajador'),
          backgroundColor: Colors.orange,
        ),
      );
      return;
    }

    Navigator.pop(context, {
      'quantity': qty,
      'trabajadorId': _selectedTrabajador?.id,
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.product.name, style: const TextStyle(fontSize: 16)),
      content: SizedBox(
        width: 300,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Price info
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Precio:', style: TextStyle(color: Colors.grey.shade600)),
                Text(
                  '\$${widget.currentPrice.toStringAsFixed(2)}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Quantity input
            TextField(
              controller: _qtyController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Cantidad',
                helperText:
                    'Disponible: ${formatQuantity(widget.available)} ${widget.product.unidadMedida ?? 'UN'}',
                errorText: _qtyError,
                suffix: Text(widget.product.unidadMedida ?? 'UN'),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              autofocus: !widget.needsWorker,
              onChanged: (_) {
                if (_qtyError != null) setState(() => _qtyError = null);
              },
              onSubmitted: (_) => _submit(),
            ),

            // Worker selector (only for Trabajadores destino)
            if (widget.needsWorker) ...[
              const SizedBox(height: 16),
              if (_isLoading)
                const Center(child: CircularProgressIndicator())
              else if (_trabajadores.isEmpty)
                const Text(
                  'No hay trabajadores descargados. Descargue el catálogo con conexión.',
                  style: TextStyle(color: Colors.orange),
                )
              else
                DropdownButtonFormField<Trabajador>(
                  value: _selectedTrabajador,
                  decoration: InputDecoration(
                    labelText: 'Trabajador *',
                    border: const OutlineInputBorder(),
                    isDense: true,
                    filled: _selectedTrabajador == null,
                    fillColor: Colors.orange.shade50,
                  ),
                  items: _trabajadores
                      .map((t) => DropdownMenuItem(
                            value: t,
                            child: Text(t.nombre, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (t) => setState(() => _selectedTrabajador = t),
                  hint: const Text('Seleccione...'),
                  isExpanded: true,
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCELAR'),
        ),
        ElevatedButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.add_shopping_cart, size: 18),
          label: const Text('AGREGAR'),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.green,
            foregroundColor: Colors.white,
          ),
        ),
      ],
    );
  }
}
