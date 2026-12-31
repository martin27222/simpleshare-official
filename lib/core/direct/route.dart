// WHAT: Ein Weg zu einem Gerät auf dem Direktweg: Adresse, Port, Art (PLAN D19, PROTOCOL §7).
// WHY: eigener Typ: Finden liefert ihn, `decide` wählt ihn aus, der Client benutzt ihn – unverändert.

import 'package:simpleshare/core/protocol/models.dart';

class DirectRoute {
  const DirectRoute({required this.ip, required this.port, required this.kind});

  final String ip;
  final int port;
  final AddressKind kind;

  @override
  bool operator ==(Object other) =>
      other is DirectRoute && other.ip == ip && other.port == port && other.kind == kind;

  @override
  int get hashCode => Object.hash(ip, port, kind);

  @override
  String toString() => '${kind.name}:$ip:$port';
}

/// Was der Sync über die Erreichbarkeit wissen und melden darf – nur Fakten (PLAN §4 „Finden").
abstract interface class RouteFacts {
  /// Gerät → per `hello` geprüfte, noch frische Wege.  Kopie: bleibt für eine Entscheidung fest.
  Map<String, List<DirectRoute>> routes();

  /// Eine Übertragung auf diesem Weg ist gescheitert.
  void reportFailure(String deviceId, DirectRoute route);

  /// Ein `hello` auf diesem Weg hat geklappt (Wiederholungsrunde, Wegwechsel).
  void reportSuccess(String deviceId, DirectRoute route);

  /// Alle je geprüften Wege eines Geräts, auch gescheiterte und veraltete (Kandidaten für eine
  /// neue Prüfung).
  List<DirectRoute> known(String deviceId);
}
