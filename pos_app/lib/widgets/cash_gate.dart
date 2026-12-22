import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/providers.dart';
import '../screens/cash_session_screen.dart';

/// Returns true when today's caja is open. Otherwise asks the seller to open
/// it (closing first one left open on another day) and returns whether it was
/// done. The cart is never touched.
Future<bool> ensureCashSessionToday(BuildContext context) async {
  final caja = context.read<CashSessionProvider>();
  await caja.refresh();
  if (caja.isOpenToday) return true;
  if (!context.mounted) return false;

  final stale = caja.isStale;
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(stale ? 'Caja sin cerrar' : 'Caja cerrada'),
      content: Text(stale
          ? 'La caja de un día anterior sigue abierta. Ciérrela y abra la de hoy para poder vender. '
              'El carrito se conserva.'
          : 'Abra la caja del día con su saldo inicial para poder vender. El carrito se conserva.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCELAR')),
        ElevatedButton(
          key: const Key('caja-gate-go'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(stale ? 'CERRAR CAJA ANTERIOR' : 'ABRIR CAJA'),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return false;

  await Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => const CashSessionScreen(popWhenOpened: true)),
  );
  return caja.isOpenToday;
}

/// Tells that the almacén cannot change while the caja is open and offers to
/// go and close it.
Future<void> showCloseCajaBeforeAlmacen(BuildContext context) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Caja abierta'),
      content: const Text('Cierre la caja antes de cambiar el almacén.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('CANCELAR')),
        ElevatedButton(onPressed: () => Navigator.pop(context, true), child: const Text('IR A CAJA')),
      ],
    ),
  );
  if (go == true && context.mounted) await Navigator.pushNamed(context, '/caja');
}
