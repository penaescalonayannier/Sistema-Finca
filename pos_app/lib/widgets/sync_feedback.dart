import 'package:flutter/material.dart';
import '../providers/providers.dart';

/// Shows the last sync error. On an expired session (HTTP 401) it offers to
/// log in again; local sales are kept and retried after login.
void showSyncErrorSnackBar(BuildContext context, SyncProvider sync) {
  final error = sync.error;
  if (error == null) return;

  final messenger = ScaffoldMessenger.of(context);
  if (sync.sessionExpired) {
    messenger.showSnackBar(
      SnackBar(
        content: const Text(
          'Sesión vencida, vuelva a iniciar sesión. Las ventas locales se conservan.',
        ),
        backgroundColor: Colors.red,
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'INICIAR SESIÓN',
          textColor: Colors.white,
          onPressed: () => Navigator.of(context).pushNamed('/login'),
        ),
      ),
    );
    return;
  }

  messenger.showSnackBar(
    SnackBar(
      content: Text('No se pudo sincronizar; las ventas siguen pendientes. Error: $error'),
      backgroundColor: Colors.red,
    ),
  );
}

/// Expired session (HTTP 401) during an online operation: offers to log in
/// again. The form stays open with its data.
void showSessionExpiredSnackBar(BuildContext context) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: const Text('Sesión vencida, vuelva a iniciar sesión.'),
      backgroundColor: Colors.red,
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
        label: 'INICIAR SESIÓN',
        textColor: Colors.white,
        onPressed: () => Navigator.of(context).pushNamed('/login'),
      ),
    ),
  );
}
