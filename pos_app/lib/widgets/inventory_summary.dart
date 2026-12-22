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

/// [items] split in "Con existencias" and "Sin existencias" by their current
/// [quantity], keeping the order. A section without items is left out.
List<Widget> _stockSections<T>(
  List<T> items, {
  required double Function(T item) quantity,
  required List<Widget> Function(T item) row,
}) {
  bool hasStock(T item) => roundQuantity(quantity(item)) > 0;
  List<Widget> section(String title, String key, MaterialColor color, List<T> items) => [
        if (items.isNotEmpty) ...[
          Container(
            margin: const EdgeInsets.only(top: 8, bottom: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(color: color.shade50, borderRadius: BorderRadius.circular(6)),
            child: Row(
              children: [
                Expanded(
                  child: Text('$title (${items.length})',
                      key: Key(key), style: TextStyle(fontWeight: FontWeight.bold, color: color.shade800)),
                ),
                Text('Existencia', style: TextStyle(fontSize: 12, color: color.shade800)),
              ],
            ),
          ),
          for (final item in items) ...row(item),
        ],
      ];
  return [
    ...section('Con existencias', 'inventory-in-stock-title', Colors.green, items.where(hasStock).toList()),
    ...section('Sin existencias', 'inventory-no-stock-title', Colors.red,
        items.where((item) => !hasStock(item)).toList()),
  ];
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
        ..._stockSections(products, quantity: (product) => product.stock, row: (product) => [_row(product), const Divider(height: 1)]),
      ],
    );
  }

  Widget _row(Product product) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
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
    );
  }
}

/// Inicial, Vendido, Entradas/ajustes and Actual per product of [session].
/// Without a known opening inventory it says why instead of showing zeros.
/// The current stock is on the right; a product that did not move has no detail.
/// Keys: `inventory-<id>-current`, and `-initial|sold|adjustment` when it moved.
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
              : _stockSections(lines, quantity: (line) => line.current, row: _rows),
    );
  }

  /// Name and current stock; below, the labelled movement that explains it.
  static List<Widget> _rows(InventoryLine line) {
    final id = line.productId;
    final moved = line.sold != 0 || line.adjustment != 0;
    final color = line.current > 0 ? Colors.green.shade800 : Colors.red.shade700;
    final muted = TextStyle(fontSize: 12, color: Colors.grey.shade700);
    Widget value(String label, String name, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: muted),
            const SizedBox(width: 4),
            Text(text,
                key: Key('inventory-$id-$name'),
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
          ],
        );
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: _ProductLabel(name: line.name, detail: line.code)),
                const SizedBox(width: 8),
                Text(formatQuantity(line.current),
                    key: Key('inventory-$id-current'),
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color)),
                const SizedBox(width: 4),
                Text(line.unidadMedida ?? 'UN', style: TextStyle(fontSize: 12, color: color)),
              ],
            ),
            const SizedBox(height: 2),
            if (moved)
              Wrap(
                spacing: 14,
                children: [
                  value('Inicial', 'initial', formatQuantity(line.initial)),
                  value('Vendido', 'sold', formatQuantity(line.sold)),
                  value('Entradas/ajustes', 'adjustment',
                      '${line.adjustment > 0 ? '+' : ''}${formatQuantity(line.adjustment)}'),
                ],
              )
            else
              Text('Sin movimiento', style: muted),
          ],
        ),
      ),
      const Divider(height: 1),
    ];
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
