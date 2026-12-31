// WHAT: Bekannte Adressen der anderen Geräte, wie sie in `addresses.json` stehen (PLAN D23, PROTOCOL §8).
// WHY: reine Modelle: Merken, Kürzen und Übernehmen aus dem Adressbuch sind ohne Netz testbar.

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';

List<String> _readStrings(Map<String, Object?> json, String key) => readField<List<Object?>>(
  json,
  key,
).map((Object? e) => e is String ? e : throw FormatException('Feld "$key": kein Text')).toList();

DateTime? _readOptionalTime(Map<String, Object?> json, String key) =>
    json[key] == null ? null : readTime(json, key);

class DeviceAddresses {
  const DeviceAddresses({
    required this.port,
    required this.fixed,
    required this.tailnet,
    required this.lan,
    required this.presenceAt,
    required this.confirmedAt,
  });

  factory DeviceAddresses.fromJson(Map<String, Object?> json) => DeviceAddresses(
    port: switch (readOptional<int>(json, 'port')) {
      null => null,
      final int port => checkPort(port),
    },
    fixed: _readStrings(json, 'fixed'),
    tailnet: readOptional<String>(json, 'tailnet'),
    lan: _readStrings(json, 'lan'),
    presenceAt: _readOptionalTime(json, 'presenceAt'),
    // WHY optional: Feld kam nach v0.1.12 dazu; ältere Dateien kennen es nicht = nichts bestätigt.
    confirmedAt: switch (readOptional<Map<String, Object?>>(json, 'confirmedAt')) {
      null => const <String, DateTime>{},
      final Map<String, Object?> times => <String, DateTime>{
        for (final String ip in times.keys) ip: readTime(times, ip),
      },
    },
  );

  static const DeviceAddresses none = DeviceAddresses(
    port: null,
    fixed: <String>[],
    tailnet: null,
    lan: <String>[],
    presenceAt: null,
    confirmedAt: <String, DateTime>{},
  );

  /// Zuletzt bekannter Port des Geräts; `null` = noch nie erfahren → Standard-Port.
  final int? port;

  /// Vom Nutzer fest eingetragen (Geräte-Einstellungen).
  final List<String> fixed;
  final String? tailnet;

  /// Die letzten LAN-Adressen, neueste zuerst.
  final List<String> lan;

  /// Stand des zuletzt übernommenen Adressbuch-Eintrags.
  /// WHY: der Server könnte einen älteren, echten Eintrag erneut hinlegen.
  final DateTime? presenceAt;

  /// Adresse → wann sie zuletzt per `hello` bestätigt wurde (Detailansicht).  Nur für Adressen,
  /// die noch gemerkt sind.  WHY gespeichert statt aus `Reachability`: die vergisst beim Neustart.
  final Map<String, DateTime> confirmedAt;

  /// Zuletzt per `hello` bestätigt (irgendeine Adresse); `null` = nie.
  DateTime? get lastConfirmed => confirmedAt.values.fold<DateTime?>(
    null,
    (DateTime? a, DateTime b) => a == null || b.isAfter(a) ? b : a,
  );

  /// Baut den neuen Stand und vergisst Zeitpunkte von Adressen, die nicht mehr gemerkt sind.
  DeviceAddresses _copy({
    int? port,
    List<String>? fixed,
    String? tailnet,
    List<String>? lan,
    DateTime? presenceAt,
    Map<String, DateTime>? confirmedAt,
  }) {
    final List<String> newFixed = fixed ?? this.fixed;
    final String? newTailnet = tailnet ?? this.tailnet;
    final List<String> newLan = lan ?? this.lan;
    final Set<String> kept = <String>{...newFixed, ?newTailnet, ...newLan};
    return DeviceAddresses(
      port: port ?? this.port,
      fixed: newFixed,
      tailnet: newTailnet,
      lan: newLan,
      presenceAt: presenceAt ?? this.presenceAt,
      confirmedAt: <String, DateTime>{
        for (final MapEntry<String, DateTime> e in (confirmedAt ?? this.confirmedAt).entries)
          if (kept.contains(e.key)) e.key: e.value,
      },
    );
  }

  DeviceAddresses withFixed(List<String> ips) => _copy(fixed: ips);

  /// Merkt einen Weg, der um [at] per `hello` bestätigt wurde.
  DeviceAddresses withVerified(DirectRoute route, DateTime at) {
    final Map<String, DateTime> times = <String, DateTime>{...confirmedAt, route.ip: at};
    return switch (route.kind) {
      AddressKind.tailnet => _copy(port: route.port, tailnet: route.ip, confirmedAt: times),
      AddressKind.lan => _copy(
        port: route.port,
        lan: _newestFirst(<String>[route.ip], lan),
        confirmedAt: times,
      ),
    };
  }

  /// Übernimmt einen geprüften Adressbuch-Eintrag.  Adressen außerhalb der erlaubten Bereiche
  /// fallen weg; die Art bestimmt dieses Gerät selbst, nicht der Eintrag.
  DeviceAddresses withPresence(Presence presence, PeerPolicy policy) {
    final List<String> ips = presence.addrs.map((PresenceAddress a) => a.ip).toList();
    List<String> ofKind(AddressKind kind) =>
        ips.where((String ip) => policy.kindOfText(ip) == kind).toList();
    return _copy(
      port: presence.port,
      tailnet: ofKind(AddressKind.tailnet).firstOrNull,
      lan: _newestFirst(ofKind(AddressKind.lan), lan),
      presenceAt: presence.updatedAt,
    );
  }

  static List<String> _newestFirst(List<String> newer, List<String> older) =>
      <String>{...newer, ...older}.take(config.maxLanAddresses).toList();

  /// Alle Wege, die sich ansprechen lassen: feste Adressen, Tailnet, letzte LAN-Adressen.
  List<DirectRoute> candidates(PeerPolicy policy) => <String>{...fixed, ?tailnet, ...lan}
      .map(
        (String ip) => switch (policy.kindOfText(ip)) {
          null => null,
          final AddressKind kind => DirectRoute(
            ip: ip,
            port: port ?? config.directDefaultPort,
            kind: kind,
          ),
        },
      )
      .nonNulls
      .toList();

  Map<String, Object?> toJson() => <String, Object?>{
    'port': port,
    'fixed': fixed,
    'tailnet': tailnet,
    'lan': lan,
    'presenceAt': presenceAt?.millisecondsSinceEpoch,
    'confirmedAt': <String, Object?>{
      for (final MapEntry<String, DateTime> e in confirmedAt.entries)
        e.key: e.value.millisecondsSinceEpoch,
    },
  };
}

/// Was dieses Gerät zuletzt ins Adressbuch geschrieben hat.
class PublishedPresence {
  const PublishedPresence({required this.port, required this.ips, required this.at});

  factory PublishedPresence.fromJson(Map<String, Object?> json) => PublishedPresence(
    port: checkPort(readField<int>(json, 'port')),
    ips: _readStrings(json, 'ips'),
    at: readTime(json, 'at'),
  );

  final int port;
  final List<String> ips;
  final DateTime at;

  bool matches(int otherPort, List<String> otherIps) =>
      port == otherPort && ips.length == otherIps.length && ips.toSet().containsAll(otherIps);

  Map<String, Object?> toJson() => <String, Object?>{
    'port': port,
    'ips': ips,
    'at': at.millisecondsSinceEpoch,
  };
}

/// Inhalt von `addresses.json`.
class KnownAddresses {
  const KnownAddresses({required this.devices, required this.published});

  factory KnownAddresses.fromJson(Map<String, Object?> json) => KnownAddresses(
    devices: <String, DeviceAddresses>{
      for (final MapEntry<String, Object?> e in readField<Map<String, Object?>>(
        json,
        'devices',
      ).entries)
        checkId(e.key, 'devices'): switch (e.value) {
          final Map<String, Object?> device => DeviceAddresses.fromJson(device),
          _ => throw const FormatException('devices: kein Objekt'),
        },
    },
    published: switch (readOptional<Map<String, Object?>>(json, 'published')) {
      null => null,
      final Map<String, Object?> published => PublishedPresence.fromJson(published),
    },
  );

  static const KnownAddresses empty = KnownAddresses(
    devices: <String, DeviceAddresses>{},
    published: null,
  );

  final Map<String, DeviceAddresses> devices;
  final PublishedPresence? published;

  DeviceAddresses of(String deviceId) => devices[deviceId] ?? DeviceAddresses.none;

  KnownAddresses withDevice(String deviceId, DeviceAddresses addresses) => KnownAddresses(
    devices: <String, DeviceAddresses>{...devices, deviceId: addresses},
    published: published,
  );

  KnownAddresses withPublished(PublishedPresence presence) =>
      KnownAddresses(devices: devices, published: presence);

  Map<String, Object?> toJson() => <String, Object?>{
    'devices': <String, Object?>{
      for (final MapEntry<String, DeviceAddresses> e in devices.entries) e.key: e.value.toJson(),
    },
    'published': published?.toJson(),
  };
}
