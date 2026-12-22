import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../providers/providers.dart';
import '../utils/money.dart';
import '../utils/quantity.dart';

class _InventoryCard extends StatelessWidget {
  final String title;
  final List<Widget> children;

  const _InventoryCard({required this.title, required this.children});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Downloads the catalog and refreshes the caja. Always optional: an error is
/// shown here (a snack bar would cover the button that opens the caja) and
/// nothing typed on the screen is lost.
class _DownloadCatalogButton extends StatefulWidget {
  const _DownloadCatalogButton();

  @override
  State<_DownloadCatalogButton> createState() => _DownloadCatalogButtonState();
}

class _DownloadCatalogButtonState extends State<_DownloadCatalogButton> {
  String? _error;
  bool _sessionExpired = false;

  Future<void> _download() async {
    final sync = context.read<SyncProvider>();
    final products = context.read<ProductsProvider>();
    final caja = context.read<CashSessionProvider>();
    setState(() => _error = null);
    await sync.syncProducts();
    final error = sync.error;
    if (error != null) {
      if (!mounted) return;
      setState(() {
        _sessionExpired = sync.sessionExpired;
        _error = _sessionExpired ? 'Sesión vencida, vuelva a iniciar sesión.' : error;
      });
      return;
    }
    await products.loadProducts();
    await caja.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final isSyncing = context.watch<SyncProvider>().isSyncing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          key: const Key('inventory-download'),
          onPressed: isSyncing ? null : _download,
          icon: const Icon(Icons.cloud_download),
          label: Text(isSyncing ? 'Descargando...' : 'Descargar productos'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 4),
          Text(
            'No se pudieron descargar los productos: $_error',
            key: const Key('inventory-download-error'),
            style: TextStyle(color: Colors.red.shade700),
          ),
          if (_sessionExpired)
            TextButton(
              onPressed: () => Navigator.pushNamed(context, '/login'),
              child: const Text('INICIAR SESIÓN'),
            ),
        ],
      ],
    );
  }
}

/// Inventory held before opening the caja. Quantities are never added up,
/// because products have different units. Keys: `inventory-<id>-stock`.
class HeldInventoryCard extends StatelessWidget {
  final List<Product> products;

  const HeldInventoryCard({super.key, required this.products});

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) {
      return const _InventoryCard(
        title: 'Inventario que posee',
        children: [
          Text(
            'No hay productos descargados. Puede descargarlos ahora o abrir la caja y hacerlo después.',
            key: Key('inventory-not-downloaded'),
          ),
          SizedBox(height: 8),
          _DownloadCatalogButton(),
        ],
      );
    }
    final outOfStock = products.where((p) => p.stock <= 0).length;
    final value = products.fold(0.0, (sum, p) => p.stock > 0 ? sum + p.stock * p.price : sum);
    return _InventoryCard(
      title: 'Inventario que posee',
      children: [
        Wrap(
          spacing: 16,
          children: [
            Text('${products.length} ${products.length == 1 ? 'producto' : 'productos'}',
                key: const Key('inventory-products')),
            Text('$outOfStock ${outOfStock == 1 ? 'agotado' : 'agotados'}',
                key: const Key('inventory-out-of-stock'),
                style: TextStyle(color: outOfStock > 0 ? Colors.red.shade700 : null)),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Expanded(child: Text('Valor a precio de venta')),
            Text(formatMoney(value),
                key: const Key('inventory-value'), style: const TextStyle(fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 8),
        const _DownloadCatalogButton(),
        const Divider(),
        for (final product in products)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                Expanded(child: _ProductLabel(name: product.name, detail: product.code)),
                const SizedBox(width: 8),
                Text(
                  '${formatQuantity(product.stock)} ${product.unidadMedida ?? 'UN'}',
                  key: Key('inventory-${product.id}-stock'),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: product.stock > 0 ? Colors.green.shade800 : Colors.red.shade700,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// Inicial, Vendido, Entradas/ajustes and Actual per product of [session].
/// Without a known opening inventory it says why instead of showing zeros.
/// Keys: `inventory-<id>-initial|sold|adjustment|current`.
class InventoryMovementCard extends StatelessWidget {
  final CashSession session;

  /// Null when the opening inventory is not known.
  final List<InventoryLine>? lines;

  const InventoryMovementCard({super.key, required this.session, required this.lines});

  List<Widget> _buildUnknown() => switch (session.inventoryStatus) {
        InventoryStatus.pending when session.isOpen => const [
            Text('Inventario inicial pendiente de descargar', key: Key('inventory-pending')),
            SizedBox(height: 8),
            _DownloadCatalogButton(),
          ],
        InventoryStatus.unsupported => const [
            Text('Esta caja se abrió con una versión anterior, que no registraba el inventario.',
                key: Key('inventory-unavailable')),
          ],
        _ => const [
            Text('No se registró el inventario de esta caja.', key: Key('inventory-not-recorded')),
          ],
      };

  @override
  Widget build(BuildContext context) {
    final lines = this.lines;
    return _InventoryCard(
      title: 'Inventario',
      children: lines == null
          ? _buildUnknown()
          : lines.isEmpty
              ? const [Text('El almacén no tiene productos.', key: Key('inventory-empty'))]
              : [
                  _cells(
                    ['Inicial', 'Vendido', 'Entradas/ajustes', 'Actual'],
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey.shade700),
                  ),
                  for (final line in lines) ...[
                    const Divider(height: 12),
                    _ProductLabel(name: line.name, detail: '${line.code} · ${line.unidadMedida ?? 'UN'}'),
                    const SizedBox(height: 2),
                    _cells(
                      [
                        formatQuantity(line.initial),
                        formatQuantity(line.sold),
                        '${line.adjustment > 0 ? '+' : ''}${formatQuantity(line.adjustment)}',
                        formatQuantity(line.current),
                      ],
                      id: line.productId,
                    ),
                  ],
                ],
    );
  }

  static Widget _cells(List<String> values, {String? id, TextStyle? style}) {
    const names = ['initial', 'sold', 'adjustment', 'current'];
    return Row(
      children: [
        for (var i = 0; i < values.length; i++)
          Expanded(
            flex: i == 2 ? 3 : 2,
            child: Text(values[i],
                key: id == null ? null : Key('inventory-$id-${names[i]}'),
                textAlign: TextAlign.end,
                style: style),
          ),
      ],
    );
  }
}

class _ProductLabel extends StatelessWidget {
  final String name;
  final String detail;

  const _ProductLabel({required this.name, required this.detail});

  @override
  Widget build(BuildContext context) {
    return Text.rich(TextSpan(
      text: name,
      style: const TextStyle(fontWeight: FontWeight.w600),
      children: [
        TextSpan(
          text: '  $detail',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.normal, color: Colors.grey.shade600),
        ),
      ],
    ));
  }
}
