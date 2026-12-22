import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/providers.dart';
import '../screens/checkout_screen.dart';

class CartDrawer extends StatelessWidget {
  const CartDrawer({super.key});

  Future<void> _checkout(BuildContext context) async {
    // Get provider reference BEFORE closing drawer
    final productsProvider = context.read<ProductsProvider>();
    final navigator = Navigator.of(context);

    // Close drawer first
    navigator.pop();

    // Navigate to checkout screen
    final result = await navigator.push<bool>(
      MaterialPageRoute(builder: (_) => const CheckoutScreen()),
    );

    if (result == true) {
      // Reload products to update stock from SQLite
      await productsProvider.loadProducts();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Drawer(
      width: MediaQuery.of(context).size.width * 0.85,
      child: SafeArea(
        child: Column(
          children: [
            // Header
            Container(
              padding: const EdgeInsets.all(16),
              color: Colors.green,
              child: Row(
                children: [
                  const Icon(Icons.shopping_cart, color: Colors.white),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Carrito',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Consumer<CartProvider>(
                    builder: (context, cart, _) {
                      if (cart.isNotEmpty) {
                        return TextButton(
                          onPressed: () {
                            cart.clear();
                          },
                          child: const Text(
                            'VACIAR',
                            style: TextStyle(color: Colors.white70),
                          ),
                        );
                      }
                      return const SizedBox.shrink();
                    },
                  ),
                ],
              ),
            ),

            // Cart items
            Expanded(
              child: Consumer<CartProvider>(
                builder: (context, cart, _) {
                  if (cart.isEmpty) {
                    return const Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.shopping_cart_outlined,
                            size: 64,
                            color: Colors.grey,
                          ),
                          SizedBox(height: 16),
                          Text(
                            'Carrito vacío',
                            style: TextStyle(
                              fontSize: 18,
                              color: Colors.grey,
                            ),
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Agregue productos tocándolos',
                            style: TextStyle(color: Colors.grey),
                          ),
                        ],
                      ),
                    );
                  }

                  return ListView.builder(
                    itemCount: cart.items.length,
                    itemBuilder: (context, index) {
                      final item = cart.items[index];
                      return CartItemTile(
                        item: item,
                        index: index,
                      );
                    },
                  );
                },
              ),
            ),

            // Footer with total and checkout
            Consumer<CartProvider>(
              builder: (context, cart, _) {
                if (cart.isEmpty) return const SizedBox.shrink();

                return Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.1),
                        blurRadius: 4,
                        offset: const Offset(0, -2),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      // Summary
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Productos:'),
                          Text('${cart.itemCount}'),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Cantidad total:'),
                          Text(cart.totalQuantity.toStringAsFixed(2)),
                        ],
                      ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'TOTAL:',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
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
                      const SizedBox(height: 16),

                      // Checkout button
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () => _checkout(context),
                          icon: const Icon(Icons.check),
                          label: const Text('COMPLETAR VENTA'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.green,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 16),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class CartItemTile extends StatelessWidget {
  final CartItem item;
  final int index;

  const CartItemTile({
    super.key,
    required this.item,
    required this.index,
  });

  void _editQuantity(BuildContext context) async {
    final cart = context.read<CartProvider>();
    final messenger = ScaffoldMessenger.of(context);
    final available = cart.availableFor(item.product, excludeIndex: index);

    final result = await showDialog<double>(
      context: context,
      builder: (context) => _QuantityDialog(
        item: item,
        available: available,
      ),
    );

    if (result != null && !cart.updateQuantity(index, result)) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Stock insuficiente de ${item.product.name}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.read<CartProvider>();

    return Dismissible(
      key: ValueKey(item.id),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: Colors.red,
        child: const Icon(Icons.delete, color: Colors.white),
      ),
      onDismissed: (_) {
        cart.removeItem(index);
      },
      child: ListTile(
        title: Text(
          item.product.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '\$${item.price.toStringAsFixed(2)} x ${item.quantity}',
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '\$${item.total.toStringAsFixed(2)}',
              style: const TextStyle(
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.edit, size: 20),
              onPressed: () => _editQuantity(context),
            ),
          ],
        ),
        onTap: () => _editQuantity(context),
      ),
    );
  }
}

/// Edits a cart line quantity, bounded by the stock not used by other lines.
class _QuantityDialog extends StatefulWidget {
  final CartItem item;
  final double available;

  const _QuantityDialog({required this.item, required this.available});

  @override
  State<_QuantityDialog> createState() => _QuantityDialogState();
}

class _QuantityDialogState extends State<_QuantityDialog> {
  late final TextEditingController _controller;
  String? _error;

  String get _unit => widget.item.product.unidadMedida ?? 'UN';

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.item.quantity.toString());
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final qty = double.tryParse(_controller.text.replaceAll(',', '.'));
    if (qty == null || qty < 0) {
      setState(() => _error = 'Cantidad inválida');
      return;
    }
    if (qty > widget.available + 1e-9) {
      setState(() => _error = 'Máximo disponible: ${widget.available.toStringAsFixed(2)} $_unit');
      return;
    }
    Navigator.pop(context, qty);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.item.product.name),
      content: TextField(
        controller: _controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: 'Cantidad',
          helperText: 'Disponible: ${widget.available.toStringAsFixed(2)} $_unit',
          errorText: _error,
          suffix: Text(_unit),
          border: const OutlineInputBorder(),
        ),
        autofocus: true,
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        onSubmitted: (_) => _save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCELAR'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 0.0),
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: const Text('ELIMINAR'),
        ),
        ElevatedButton(
          onPressed: _save,
          child: const Text('GUARDAR'),
        ),
      ],
    );
  }
}
