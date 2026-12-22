import '../models/sale.dart';

/// Destinos the POS may use. For now only Población is sold from the POS.
///
/// To re-enable the others, add them here, e.g.
/// `{DestinoSalida.poblacion, DestinoSalida.trabajadores, DestinoSalida.comedor}`.
/// Every path of the other destinos (worker dropdown, worker debt, worker and
/// comedor prices) is still in the code and works again as soon as they are
/// listed here.
const Set<DestinoSalida> enabledDestinos = {DestinoSalida.poblacion};

/// Destino of a new cart and fallback for a destino that is not enabled.
const DestinoSalida defaultDestino = DestinoSalida.poblacion;

/// [requested] when it is enabled; otherwise [defaultDestino].
DestinoSalida resolveDestino(DestinoSalida? requested, {Set<DestinoSalida> enabled = enabledDestinos}) {
  return requested != null && enabled.contains(requested) ? requested : defaultDestino;
}
