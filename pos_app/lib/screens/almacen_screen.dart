import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/models.dart';
import '../providers/providers.dart';
import '../services/services.dart';
import '../widgets/cash_gate.dart';

/// Binds the device to one almacen of the user's finca. Every product
/// download and every sale of this device uses that almacen.
class AlmacenScreen extends StatefulWidget {
  const AlmacenScreen({super.key});

  @override
  State<AlmacenScreen> createState() => _AlmacenScreenState();
}

class _AlmacenScreenState extends State<AlmacenScreen> {
  List<Almacen> _almacenes = [];
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;
  bool _offline = false;

  static const _offlineMessage =
      'Sin conexión con el servidor. Para configurar el almacén del '
      'dispositivo se necesita conexión. Conéctese a la red y toque Reintentar.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _offline = false;
    });
    final auth = context.read<AuthProvider>();
    try {
      // Fail immediately without network instead of waiting for a timeout.
      if (!await SyncService().hasInternetConnection()) {
        if (!mounted) return;
        setState(() {
          _offline = true;
          _error = _offlineMessage;
          _isLoading = false;
        });
        return;
      }
      final almacenes = await auth.fetchAlmacenes();
      if (!mounted) return;
      setState(() {
        _almacenes = almacenes;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final offline = ApiService.isUnreachable(e);
      setState(() {
        _offline = offline;
        _error = offline ? _offlineMessage : e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _logout() async {
    await context.read<AuthProvider>().logout();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil('/login', (_) => false);
  }

  Future<void> _select(Almacen almacen) async {
    final auth = context.read<AuthProvider>();
    final sync = context.read<SyncProvider>();
    final products = context.read<ProductsProvider>();
    final cart = context.read<CartProvider>();

    setState(() => _isSaving = true);
    try {
      await auth.setAlmacen(almacen);
    } on CashSessionException {
      if (!mounted) return;
      setState(() => _isSaving = false);
      await showCloseCajaBeforeAlmacen(context);
      return;
    }
    cart.clear();
    await products.loadProducts();

    // Download the new almacen catalog right away when online.
    await sync.checkConnection();
    if (sync.hasConnection) {
      await sync.syncProducts();
      await products.loadProducts();
    }
    if (!mounted) return;

    // The root messenger outlives this route.
    final messenger = ScaffoldMessenger.of(context);
    Navigator.of(context).pushNamedAndRemoveUntil('/home', (_) => false);
    if (sync.error != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Almacén guardado, pero no se pudo descargar el catálogo: ${sync.error}',
          ),
          backgroundColor: Colors.orange,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Almacén del dispositivo'),
        automaticallyImplyLeading: !auth.needsAlmacen,
        actions: [
          if (auth.needsAlmacen)
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'Cerrar sesión',
              onPressed: _logout,
            ),
        ],
      ),
      body: _isLoading || _isSaving
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _offline ? Icons.wifi_off : Icons.error,
                          size: 64,
                          color: _offline ? Colors.orange : Colors.red,
                        ),
                        const SizedBox(height: 16),
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        ElevatedButton(
                          onPressed: _load,
                          child: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      color: Colors.green.shade50,
                      child: const Text(
                        'Seleccione el almacén desde el que vende este dispositivo. '
                        'Los productos y las existencias se descargan de ese almacén.',
                      ),
                    ),
                    Expanded(
                      child: _almacenes.isEmpty
                          ? const Center(
                              child: Text('La finca no tiene almacenes activos'),
                            )
                          : ListView.builder(
                              itemCount: _almacenes.length,
                              itemBuilder: (context, index) {
                                final almacen = _almacenes[index];
                                final selected = almacen.id == auth.almacenId;
                                return ListTile(
                                  leading: Icon(
                                    Icons.warehouse,
                                    color: selected ? Colors.green : Colors.grey,
                                  ),
                                  title: Text(almacen.nombre),
                                  subtitle: Text([
                                    if (almacen.inventario != null) almacen.inventario!,
                                    if (almacen.esPrincipal) 'Principal',
                                  ].join(' · ')),
                                  trailing: selected
                                      ? const Icon(Icons.check, color: Colors.green)
                                      : null,
                                  onTap: () => _select(almacen),
                                );
                              },
                            ),
                    ),
                  ],
                ),
    );
  }
}
