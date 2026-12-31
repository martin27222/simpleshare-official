// WHAT: Welche Ports der Direkt-Server nimmt und unter welchen die anderen ihn suchen (PLAN D27).
// WHY: feste Ersatz-Ports statt Zufall: Profile auf einem Handy teilen sich Adresse und Ports.  Ist der Standard-Port belegt, nimmt das nächste Profil Standard+1 usw. – der Scan prüft genau diese.

import 'package:simpleshare/core/config.dart' as config;

/// Die festen Ports ab [base].  `0` = „beliebiger freier" (nur Tests) hat keine Nachbarn.
List<int> standardPorts(int base) =>
    base == 0 ? const <int>[0] : List<int>.generate(config.directPortCount, (int i) => base + i);

/// Reihenfolge beim Öffnen: zuletzt benutzter Port, die festen Ports, zuletzt ein beliebiger freier.
/// WHY zuerst der letzte: die anderen Geräte kennen ihn schon.
List<int> bindOrder({required int last, required int base}) =>
    <int>{last, ...standardPorts(base), 0}.toList();
