// WHAT: Netz-Fakten, wie die Plattform sie meldet.  Was daraus folgt, entscheiden `core/discovery/own_addresses.dart` (Adressen) und `plan.dart` (Größengrenze).
// WHY: die Plattform meldet nur, was sie sieht; Entscheidungen fallen in einer testbaren Schicht (Entscheiden ≠ Ausführen).

import 'package:simpleshare/core/discovery/own_addresses.dart';

class NetworkFacts {
  const NetworkFacts({required this.interfaces, required this.metered});

  /// Kein Netz.
  static const NetworkFacts none = NetworkFacts(interfaces: <LocalInterface>[], metered: false);

  final List<LocalInterface> interfaces;

  /// Das System stuft die aktive Verbindung als volumenbegrenzt ein (Mobilfunk, Hotspot).
  final bool metered;
}
