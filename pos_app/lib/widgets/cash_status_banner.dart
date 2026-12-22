import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/providers.dart';
import '../utils/money.dart';

/// Open/closed state of the caja on the home screen; tap to open it.
class CashStatusBanner extends StatelessWidget {
  const CashStatusBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final caja = context.watch<CashSessionProvider>();
    if (!caja.isLoaded) return const SizedBox.shrink();

    final (MaterialColor color, IconData icon, String text) = caja.isOpenToday
        ? (
            Colors.green,
            Icons.lock_open,
            'Caja abierta · ${formatMoney(caja.expectation?.total ?? 0)} en caja'
          )
        : caja.isStale
            ? (Colors.orange, Icons.warning_amber, 'Caja de un día anterior sin cerrar')
            : (Colors.red, Icons.lock_outline, 'Caja cerrada · Toque para abrirla');

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Material(
        color: color.shade50,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: const Key('caja-status'),
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.pushNamed(context, '/caja'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              children: [
                Icon(icon, size: 18, color: color.shade700),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: color.shade900, fontWeight: FontWeight.w600),
                  ),
                ),
                Icon(Icons.chevron_right, size: 18, color: color.shade700),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
