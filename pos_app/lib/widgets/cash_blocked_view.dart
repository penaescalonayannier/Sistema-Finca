import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/providers.dart';

/// Takes the place of the products while today's caja is not open.
class CashBlockedView extends StatelessWidget {
  /// The caja could not be read; [onRetry] reads it again.
  final bool failed;
  final VoidCallback onRetry;

  const CashBlockedView({super.key, required this.failed, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final caja = context.watch<CashSessionProvider>();
    if (!caja.isLoaded && !failed) return const Center(child: CircularProgressIndicator());

    final unknown = !caja.isLoaded;
    final (title, detail, action) = unknown
        ? ('No se pudo leer la caja', 'Sin ella no se puede vender.', 'REINTENTAR')
        : caja.isStale
            ? (
                'Cierre la caja anterior para comenzar a vender',
                'Quedó abierta de otro día. Después abra la de hoy.',
                'CERRAR CAJA ANTERIOR'
              )
            : (
                'Abra la caja para comenzar a vender',
                'Cuente el saldo inicial y revise el inventario.',
                'ABRIR CAJA'
              );
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, size: 72, color: Colors.orange.shade700),
            const SizedBox(height: 16),
            Text(title,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(detail, textAlign: TextAlign.center, style: TextStyle(color: Colors.grey.shade700)),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              key: const Key('caja-blocked-go'),
              onPressed: unknown ? onRetry : () => Navigator.pushNamed(context, '/caja'),
              icon: Icon(unknown ? Icons.refresh : Icons.point_of_sale),
              label: Text(action),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
