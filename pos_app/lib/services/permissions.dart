import '../models/models.dart';

/// Client-side gating of the online inventory actions (stock entry and new
/// product). It mirrors the web and the backend, which allow these actions to
/// every authenticated role; the backend remains the authority.
class PosPermissions {
  PosPermissions._();

  static const Set<String> inventoryRoles = {'ADMIN', 'USER', 'RESPONSABLE'};

  static bool canManageInventory(User? user) =>
      user != null && inventoryRoles.contains(user.rol.trim().toUpperCase());
}
