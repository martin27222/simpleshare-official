// WHAT: Was über die Erreichbarkeit der anderen Geräte bekannt ist (PLAN D22, D24; PROTOCOL §7).
// WHY: nur im Arbeitsspeicher: nach einem Neustart ist jede alte Prüfung wertlos.  Enthält nur Fakten (geprüft um, mit welchem Ergebnis) – die Wegwahl trifft `decide`.

import 'dart:async';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/route.dart';

/// Ergebnis des letzten `hello` an eine Adresse (für die Statusanzeige, PLAN D24).
class AddressCheck {
  const AddressCheck({required this.route, required this.checkedAt, required this.ok});

  final DirectRoute route;
  final DateTime checkedAt;
  final bool ok;
}

class Reachability implements RouteFacts {
  Reachability({required this.clock});

  final Clock clock;

  /// Gerät → Adresse → letzte Prüfung.
  final Map<String, Map<String, AddressCheck>> _checks = <String, Map<String, AddressCheck>>{};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  /// Jede neue Prüfung.  WHY: auch Prüfungen, die niemand angestoßen hat (Gegenprüfung nach einem
  /// `hello`, PLAN D22), müssen die Anzeige erneuern – sonst bleibt „nicht erreichbar" stehen.
  Stream<void> get changes => _changes.stream;

  /// Gerät, das eben erreichbar wurde (vorher kein frischer Weg).  WHY: ein Element, das nur
  /// direkt gehen darf (Freund, PLAN D45 E8), soll dann sofort losgehen, nicht erst beim Abruf.
  Stream<String> get reached => _reached.stream;
  final StreamController<String> _reached = StreamController<String>.broadcast();

  void record(String deviceId, DirectRoute route, {required bool ok}) {
    final bool before = hasFresh(deviceId, (DirectRoute _) => true);
    (_checks[deviceId] ??= <String, AddressCheck>{})[route.ip] = AddressCheck(
      route: route,
      checkedAt: clock(),
      ok: ok,
    );
    _changes.add(null);
    if (ok && !before) {
      _reached.add(deviceId);
    }
  }

  bool _fresh(AddressCheck check) =>
      check.ok && clock().difference(check.checkedAt) <= config.reachableMaxAge;

  /// Genau dieser Weg (Adresse UND Port) zuletzt erfolgreich geprüft und noch frisch?
  /// WHY mit Port: ein zweites Profil auf demselben Handy hat dieselbe Adresse; öffnet es die App
  /// neu, kann es einen anderen Port haben – der alte Erfolg sagt über den neuen nichts.
  bool isFresh(String deviceId, DirectRoute route) => switch (_checks[deviceId]?[route.ip]) {
    null => false,
    final AddressCheck check => _fresh(check) && check.route == route,
  };

  bool hasFresh(String deviceId, bool Function(DirectRoute route) test) =>
      checks(deviceId).any((AddressCheck c) => _fresh(c) && test(c.route));

  /// Alle Prüfungen eines Geräts, neueste zuerst.
  List<AddressCheck> checks(String deviceId) =>
      (_checks[deviceId]?.values.toList() ?? <AddressCheck>[])
        ..sort((AddressCheck a, AddressCheck b) => b.checkedAt.compareTo(a.checkedAt));

  @override
  Map<String, List<DirectRoute>> routes() => <String, List<DirectRoute>>{
    for (final String deviceId in _checks.keys)
      deviceId: checks(deviceId).where(_fresh).map((AddressCheck c) => c.route).toList(),
  };

  @override
  void reportFailure(String deviceId, DirectRoute route) => record(deviceId, route, ok: false);

  @override
  void reportSuccess(String deviceId, DirectRoute route) => record(deviceId, route, ok: true);

  @override
  List<DirectRoute> known(String deviceId) =>
      checks(deviceId).map((AddressCheck c) => c.route).toList();
}
