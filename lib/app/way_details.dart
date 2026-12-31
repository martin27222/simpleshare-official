// WHAT: Was die Detailansicht eines Wegs (WLAN, Tailnet, WebDAV) zu einem Gerät zeigt, und was aus einer Adress-Eingabe folgt (PLAN D23, D24).
// WHY: rein: Anzeige und Entscheidung sind ohne Netz und ohne Widgets testbar; der Bildschirm zeigt nur.

import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/protocol/models.dart';

/// Die drei Zeilen je Gerät (PLAN D24).
enum Way {
  lan,
  tailnet,
  webdav;

  /// Der direkte Weg zu einer Adress-Art.
  static Way direct(AddressKind kind) => switch (kind) {
    AddressKind.lan => Way.lan,
    AddressKind.tailnet => Way.tailnet,
  };

  /// Art der Adressen dieses Wegs; `null` = WebDAV (keine Adressen).
  AddressKind? get kind => switch (this) {
    Way.lan => AddressKind.lan,
    Way.tailnet => AddressKind.tailnet,
    Way.webdav => null,
  };
}

/// Eine gemerkte Adresse mit allem, was über sie bekannt ist.
class AddressRow {
  const AddressRow({
    required this.ip,
    required this.fixed,
    required this.confirmedAt,
    required this.lastCheck,
  });

  final String ip;

  /// Vom Nutzer fest eingetragen (löschbar).
  final bool fixed;

  /// Zuletzt per `hello` bestätigt (gespeichert, übersteht Neustart); `null` = nie.
  final DateTime? confirmedAt;

  /// Letzte Prüfung seit dem Start der App; `null` = seitdem nicht geprüft.
  final AddressCheck? lastCheck;
}

class DirectWayDetails {
  const DirectWayDetails({required this.status, required this.current, required this.rows});

  /// Statuszeile: die frisch bestätigte Adresse, sonst die neueste Prüfung; `null` = nie geprüft.
  /// WHY nicht einfach die neueste: „Prüfen" spricht auch alte Adressen an; deren Fehlschlag kommt
  /// nach dem Erfolg der richtigen und zeigte sonst „nicht erreichbar", obwohl der Weg steht.
  final AddressCheck? status;

  /// Adresse, über die das Gerät gerade erreichbar ist (frisch bestätigt); `null` = keine.
  final AddressCheck? current;
  final List<AddressRow> rows;
}

/// [checks]: alle Prüfungen des Geräts, neueste zuerst.  [isFresh]: gilt der Weg noch als
/// erreichbar (Reachability ist die eine Quelle dafür).
DirectWayDetails directWayDetails({
  required AddressKind kind,
  required DeviceAddresses addresses,
  required List<AddressCheck> checks,
  required bool Function(DirectRoute route) isFresh,
  required PeerPolicy policy,
}) {
  final List<AddressCheck> ofKind = checks.where((AddressCheck c) => c.route.kind == kind).toList();
  final List<String> ips = addresses
      .candidates(policy)
      .where((DirectRoute r) => r.kind == kind)
      .map((DirectRoute r) => r.ip)
      .toList();
  final AddressCheck? current = ofKind
      .where((AddressCheck c) => c.ok && isFresh(c.route))
      .firstOrNull;
  return DirectWayDetails(
    status: current ?? ofKind.firstOrNull,
    current: current,
    rows: <AddressRow>[
      for (final String ip in ips)
        AddressRow(
          ip: ip,
          fixed: addresses.fixed.contains(ip),
          confirmedAt: addresses.confirmedAt[ip],
          lastCheck: ofKind.where((AddressCheck c) => c.route.ip == ip).firstOrNull,
        ),
    ],
  );
}

/// Was aus einer Eingabe in der Detailansicht von [way] folgt.
sealed class AddressStep {
  const AddressStep();
}

/// Als feste Adresse eintragen.
final class AddFixed extends AddressStep {
  const AddFixed(this.ip);

  final String ip;
}

/// Bereich nach dem Gerät durchsuchen.
final class SearchRange extends AddressStep {
  const SearchRange(this.range);

  final AddressRange range;
}

enum RejectReason {
  /// Keine private IPv4-Adresse und kein `a.b.c.*` eines LAN-Bereichs.
  invalid,

  /// Adresse gehört zum anderen Weg (z. B. Tailnet-Adresse in der WLAN-Ansicht).
  otherWay,

  /// `*` nur im WLAN: Tailnet-Adressen sind fest.
  noRangeOnTailnet,
}

final class Reject extends AddressStep {
  const Reject(this.reason);

  final RejectReason reason;
}

/// WHY keine Auswahl „WLAN oder Tailnet": die Art steht in der Adresse selbst (100.64/10 =
/// Tailnet).  Eine Auswahl könnte ihr widersprechen; die Ansicht des Wegs prüft nur, ob sie passt.
AddressStep planAddressInput(String text, AddressKind way, PeerPolicy policy) =>
    switch (policy.parseInput(text)) {
      null => const Reject(RejectReason.invalid),
      SingleAddress(:final String ip, :final AddressKind kind) =>
        kind == way ? AddFixed(ip) : const Reject(RejectReason.otherWay),
      final AddressRange range =>
        way == AddressKind.lan ? SearchRange(range) : const Reject(RejectReason.noRangeOnTailnet),
    };

/// Ergebnis einer Eingabe, für die Rückmeldung.
sealed class AddressOutcome {
  const AddressOutcome();
}

final class AddressAdded extends AddressOutcome {
  const AddressAdded(this.ip);

  final String ip;
}

final class RangeFound extends AddressOutcome {
  const RangeFound(this.ip);

  final String ip;
}

final class RangeEmpty extends AddressOutcome {
  const RangeEmpty(this.range);

  final AddressRange range;
}

final class AddressRejected extends AddressOutcome {
  const AddressRejected(this.reason);

  final RejectReason reason;
}
