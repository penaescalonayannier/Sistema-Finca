import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../providers/providers.dart';
import '../widgets/product_grid.dart';
import '../widgets/cart_drawer.dart';
import '../widgets/cash_blocked_view.dart';
import '../widgets/cash_gate.dart';
import '../widgets/cash_status_banner.dart';
import '../widgets/sync_feedback.dart';
import '../widgets/destino_selector_dialog.dart';
import '../database/database_service.dart';
import '../services/permissions.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final _searchController = TextEditingController();
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _db = DatabaseService();

  Map<String, dynamic>? _todayStats;
  List<Map<String, dynamic>> _productSummary = [];
  final bool _showStats = true;
  bool _cajaFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadProducts();
      _checkSync();
      _loadTodayStats();
      _loadCaja();
      // Listen for sync changes to refresh stats
      context.read<SyncProvider>().addListener(_onSyncChanged);
    });
  }

  /// The day may have changed while the app was in the background.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _loadCaja();
  }

  void _onSyncChanged() {
    _loadTodayStats();
  }

  Future<void> _loadCaja() async {
    try {
      await context.read<CashSessionProvider>().refresh();
      if (mounted && _cajaFailed) setState(() => _cajaFailed = false);
    } catch (_) {
      if (mounted) setState(() => _cajaFailed = true);
    }
  }

  Future<void> _loadTodayStats() async {
    try {
      final stats = await _db.getTodayStats();
      final products = await _db.getTodayProductSummary();
      if (mounted) {
        setState(() {
          _todayStats = stats;
          _productSummary = products;
        });
      }
    } catch (e) {
      // Ignore errors
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    // Remove listener to avoid memory leaks
    try {
      context.read<SyncProvider>().removeListener(_onSyncChanged);
    } catch (_) {}
    super.dispose();
  }

  Future<void> _loadProducts() async {
    final products = context.read<ProductsProvider>();
    await products.loadProducts();
  }

  Future<void> _checkSync() async {
    final sync = context.read<SyncProvider>();
    await sync.checkStatus();
  }

  Future<void> _downloadProducts() async {
    final sync = context.read<SyncProvider>();
    final products = context.read<ProductsProvider>();

    // Check connection first
    await sync.checkConnection();
    if (!sync.hasConnection) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sin conexión al servidor'),
            backgroundColor: Colors.red,
          ),
        );
      }
      return;
    }

    // Show loading
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              ),
              SizedBox(width: 16),
              Text('Descargando productos...'),
            ],
          ),
          duration: Duration(seconds: 10),
        ),
      );
    }

    final count = await sync.syncProducts();
    if (!mounted) return;

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    if (sync.error != null) {
      showSyncErrorSnackBar(context, sync);
      return;
    }
    await products.loadProducts();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$count productos descargados'),
        backgroundColor: Colors.green,
      ),
    );
  }

  void _openCart() {
    _scaffoldKey.currentState?.openEndDrawer();
  }

  Future<void> _showDestinoDialog() async {
    final cart = context.read<CartProvider>();
    final result = await showDialog<DestinoSalida>(
      context: context,
      builder: (context) => DestinoSelectorDialog(
        current: cart.destino,
        isEnabled: cart.isDestinoEnabled,
      ),
    );

    if (result == null || result == cart.destino) return;

    // Prices depend on the destino: never change them silently.
    if (cart.isNotEmpty) {
      if (!mounted) return;
      final action = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cambiar destino'),
          content: Text(
            'El carrito tiene ${cart.itemCount} producto(s). Al cambiar a '
            '"${result.label}" los precios se recalculan según el nuevo destino.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('CANCELAR'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'clear'),
              child: const Text('VACIAR CARRITO'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, 'reprice'),
              child: const Text('RECALCULAR PRECIOS'),
            ),
          ],
        ),
      );
      if (action == null) return;
      if (action == 'clear') cart.clear();
    }
    cart.setDestino(result);
  }

  Future<void> _changeAlmacen() async {
    final caja = context.read<CashSessionProvider>();
    final pending = await context.read<SyncProvider>().refreshPendingCount();
    if (!mounted) return;
    if (pending > 0) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('No se puede cambiar el almacén'),
          content: Text(
            'Hay $pending venta(s) sin sincronizar (pendientes o con error). '
            'Sincronícelas antes de cambiar el almacén del dispositivo.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('CERRAR'),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                Navigator.pushNamed(this.context, '/sync');
              },
              child: const Text('IR A SINCRONIZACIÓN'),
            ),
          ],
        ),
      );
      return;
    }
    if (caja.isOpen) {
      await showCloseCajaBeforeAlmacen(context);
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cambiar almacén'),
        content: const Text(
          'Se borrará el catálogo local y el carrito, y se descargarán los '
          'productos del nuevo almacén. ¿Desea continuar?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCELAR'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('CONTINUAR'),
          ),
        ],
      ),
    );
    if (confirm == true && mounted) {
      Navigator.pushNamed(context, '/almacen');
    }
  }

  void _logout() async {
    final pending = await context.read<SyncProvider>().refreshPendingCount();
    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cerrar sesión'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (pending > 0) ...[
              Text(
                'Hay $pending venta(s) sin sincronizar. Se conservan en el '
                'dispositivo y se enviarán al volver a iniciar sesión.',
                style: const TextStyle(
                  color: Colors.orange,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),
            ],
            const Text(
              'Para volver a iniciar sesión se necesita conexión con el '
              'servidor. Sin conexión no podrá registrar ventas.',
            ),
            const SizedBox(height: 12),
            const Text('¿Está seguro que desea cerrar sesión?'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('CANCELAR'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('SALIR'),
          ),
        ],
      ),
    );

    if (confirm == true && mounted) {
      final auth = context.read<AuthProvider>();
      await auth.logout();
      if (mounted) {
        Navigator.pushReplacementNamed(context, '/login');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      appBar: AppBar(
        title: Consumer<AuthProvider>(
          builder: (context, auth, _) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('POS Finca'),
                Text(
                  [
                    if (auth.user?.fincaName != null) auth.user!.fincaName!,
                    'Almacén: ${auth.almacenNombre ?? '-'}',
                  ].join(' · '),
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            );
          },
        ),
        actions: [
          // Destino selector
          Consumer<CartProvider>(
            builder: (context, cart, _) {
              return TextButton.icon(
                onPressed: _showDestinoDialog,
                icon: const Icon(Icons.local_shipping, color: Colors.white),
                label: Text(
                  cart.destino.label,
                  style: const TextStyle(color: Colors.white),
                ),
              );
            },
          ),

          // Sync indicator
          Consumer<SyncProvider>(
            builder: (context, sync, _) {
              if (sync.pendingSales > 0) {
                return Stack(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.sync),
                      onPressed: () => Navigator.pushNamed(context, '/sync'),
                    ),
                    Positioned(
                      right: 4,
                      top: 4,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Colors.orange,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${sync.pendingSales}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              }
              return IconButton(
                icon: const Icon(Icons.sync),
                onPressed: () => Navigator.pushNamed(context, '/sync'),
              );
            },
          ),

          // Cart button
          Consumer<CartProvider>(
            builder: (context, cart, _) {
              return Stack(
                children: [
                  IconButton(
                    icon: const Icon(Icons.shopping_cart),
                    onPressed: _openCart,
                  ),
                  if (cart.itemCount > 0)
                    Positioned(
                      right: 4,
                      top: 4,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Colors.red,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '${cart.itemCount}',
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),

          // Download products button
          Consumer<SyncProvider>(
            builder: (context, sync, _) {
              return IconButton(
                icon: sync.isSyncing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.cloud_download),
                onPressed: sync.isSyncing ? null : _downloadProducts,
                tooltip: 'Descargar productos',
              );
            },
          ),

          // Device settings and logout
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'caja') Navigator.pushNamed(context, '/caja');
              if (value == 'reporte') Navigator.pushNamed(context, '/reporte');
              if (value == 'entrada') Navigator.pushNamed(context, '/entrada-inventario');
              if (value == 'nuevo-producto') Navigator.pushNamed(context, '/nuevo-producto');
              if (value == 'almacen') _changeAlmacen();
              if (value == 'logout') _logout();
            },
            itemBuilder: (context) => [
              // Online inventory actions, only for roles allowed by the backend/web.
              if (PosPermissions.canManageInventory(context.read<AuthProvider>().user)) ...const [
                PopupMenuItem(
                  value: 'entrada',
                  child: ListTile(
                    leading: Icon(Icons.add_box),
                    title: Text('Entrada de inventario'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                PopupMenuItem(
                  value: 'nuevo-producto',
                  child: ListTile(
                    leading: Icon(Icons.new_label),
                    title: Text('Nuevo producto'),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ],
              const PopupMenuItem(
                value: 'caja',
                child: ListTile(
                  leading: Icon(Icons.point_of_sale),
                  title: Text('Caja'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'reporte',
                child: ListTile(
                  leading: Icon(Icons.assessment),
                  title: Text('Reporte de ventas'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'almacen',
                child: ListTile(
                  leading: Icon(Icons.warehouse),
                  title: Text('Cambiar almacén'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
              const PopupMenuItem(
                value: 'logout',
                child: ListTile(
                  leading: Icon(Icons.logout),
                  title: Text('Cerrar sesión'),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          const CashStatusBanner(),

          // Today's stats - clean horizontal cards (tap to refresh)
          if (_todayStats != null && _showStats)
            GestureDetector(
              onTap: _loadTodayStats,
              child: Container(
                margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                child: Row(
                children: [
                  // Sales count
                  Expanded(
                    child: _MiniStatCard(
                      value: '${_todayStats!['salesCount'] ?? 0}',
                      label: 'Ventas',
                      color: Colors.blue,
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Total amount
                  Expanded(
                    child: _MiniStatCard(
                      value: '\$${(_todayStats!['totalAmount'] ?? 0.0).toStringAsFixed(0)}',
                      label: 'Total',
                      color: Colors.green,
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Pending sync
                  Consumer<SyncProvider>(
                    builder: (context, sync, _) {
                      return Expanded(
                        child: GestureDetector(
                          onTap: sync.pendingSales > 0
                              ? () => Navigator.pushNamed(context, '/sync')
                              : null,
                          child: _MiniStatCard(
                            value: '${sync.pendingSales}',
                            label: 'Pendientes',
                            color: sync.pendingSales > 0 ? Colors.orange : Colors.grey,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
              ),
            ),

          // Today's sales - compact horizontal chips (before search)
          if (_productSummary.isNotEmpty)
            Container(
              height: 36,
              margin: const EdgeInsets.fromLTRB(8, 4, 8, 0),
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: _productSummary.length,
                itemBuilder: (context, index) {
                  final item = _productSummary[index];
                  final name = item['product_name'] as String? ?? '';
                  final unit = item['unidad_medida'] as String? ?? 'UN';
                  final qty = (item['total_quantity'] ?? 0.0) as num;
                  return Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.green.shade50,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.green.shade200),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          name.length > 12 ? '${name.substring(0, 12)}...' : name,
                          style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.green.shade600,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${qty.toStringAsFixed(qty == qty.toInt() ? 0 : 1)} $unit',
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),

          // Search bar
          if (context.watch<CashSessionProvider>().isOpenToday) Padding(
            padding: const EdgeInsets.all(8.0),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Buscar producto...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          context.read<ProductsProvider>().clearSearch();
                        },
                      )
                    : null,
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              onChanged: (value) {
                context.read<ProductsProvider>().search(value);
                setState(() {});
              },
            ),
          ),

          // Products grid
          Expanded(
            child: Consumer<ProductsProvider>(
              builder: (context, products, _) {
                // Without today's caja there is nothing to sell.
                if (!context.watch<CashSessionProvider>().isOpenToday) {
                  return CashBlockedView(failed: _cajaFailed, onRetry: _loadCaja);
                }

                if (products.isLoading) {
                  return const Center(
                    child: CircularProgressIndicator(),
                  );
                }

                if (products.error != null) {
                  return Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error, size: 64, color: Colors.red),
                        const SizedBox(height: 16),
                        Text(products.error!),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _loadProducts,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  );
                }

                if (products.isEmpty) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.inventory_2,
                              size: 80, color: Colors.grey),
                          const SizedBox(height: 24),
                          const Text(
                            'Sin productos',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Descargue el catálogo del servidor para comenzar',
                            style: TextStyle(color: Colors.grey, fontSize: 16),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 32),
                          Consumer<SyncProvider>(
                            builder: (context, sync, _) {
                              return ElevatedButton.icon(
                                onPressed: sync.isSyncing ? null : _downloadProducts,
                                icon: sync.isSyncing
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.cloud_download),
                                label: Text(sync.isSyncing
                                    ? 'DESCARGANDO...'
                                    : 'DESCARGAR PRODUCTOS'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.green,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 32,
                                    vertical: 16,
                                  ),
                                  textStyle: const TextStyle(fontSize: 16),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 16),
                          TextButton(
                            onPressed: () => Navigator.pushNamed(context, '/sync'),
                            child: const Text('Ir a sincronización avanzada'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return ProductGrid(products: products.products);
              },
            ),
          ),
        ],
      ),
      endDrawer: const CartDrawer(),

      // Floating cart summary
      bottomNavigationBar: Consumer<CartProvider>(
        builder: (context, cart, _) {
          if (cart.isEmpty) return const SizedBox.shrink();

          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.green.shade50,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.1),
                  blurRadius: 4,
                  offset: const Offset(0, -2),
                ),
              ],
            ),
            child: SafeArea(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${cart.itemCount} productos',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        Text(
                          '\$${cart.total.toStringAsFixed(2)}',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: Colors.green.shade700,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: _openCart,
                    icon: const Icon(Icons.shopping_cart_checkout),
                    label: const Text('VER CARRITO'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MiniStatCard extends StatelessWidget {
  final String value;
  final String label;
  final Color color;

  const _MiniStatCard({
    required this.value,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: Colors.grey.shade600,
            ),
          ),
        ],
      ),
    );
  }
}
