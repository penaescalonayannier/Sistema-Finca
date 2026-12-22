import 'package:flutter/material.dart';

import '../models/models.dart';

/// Destino picker. Disabled destinos stay visible, greyed out and not
/// tappable, with "No disponible". Pops the chosen destino.
class DestinoSelectorDialog extends StatelessWidget {
  final DestinoSalida current;
  final bool Function(DestinoSalida destino) isEnabled;

  const DestinoSelectorDialog({super.key, required this.current, required this.isEnabled});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Seleccione destino'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: DestinoSalida.values.map((destino) {
          final enabled = isEnabled(destino);
          return ListTile(
            enabled: enabled,
            title: Text(destino.label),
            subtitle: enabled ? null : const Text('No disponible'),
            leading: Radio<DestinoSalida>(
              value: destino,
              groupValue: current,
              onChanged: enabled ? (value) => Navigator.pop(context, value) : null,
            ),
            onTap: enabled ? () => Navigator.pop(context, destino) : null,
          );
        }).toList(),
      ),
    );
  }
}
