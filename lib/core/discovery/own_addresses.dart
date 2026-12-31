// WHAT: An welchen eigenen Adressen der Direktweg läuft: dort wird der Empfangs-Port geöffnet, und nur diese Adressen nennt das Gerät den anderen (PLAN D26, R11).
// WHY: Erlaubt-Liste und rein: eine unbekannte Schnittstelle ist automatisch zu; die Plattform meldet nur, was das System sagt (Adresse + Art des Netzes), entschieden wird hier.

import 'dart:io';

import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/protocol/models.dart';

/// Über welche Art Netz eine eigene Adresse läuft (Angabe des Betriebssystems).
/// [hotspot] = WLAN-Hotspot, den dieses Gerät selbst aufspannt (nur Android meldet ihn, H8).
enum Transport { wifi, ethernet, hotspot, vpn, cellular, other }

class LocalInterface {
  const LocalInterface({required this.ip, required this.transport, this.prefixLength, this.wifi})
    : assert(wifi == null || transport == Transport.wifi);

  final String ip;
  final Transport transport;

  /// Präfixlänge der Adresse (z. B. 24).  `null` = von der Plattform nicht gemeldet (bisher nur
  /// Android meldet sie, PLAN D42); ohne sie gilt die Schnittstelle nicht als Weg für den Browser.
  final int? prefixLength;

  /// Name und Sicherung des WLANs (PLAN D27); nur bei [Transport.wifi].  `null` = nicht gemeldet,
  /// zählt wie nicht lesbar (nie vertraut).
  final WifiName? wifi;
}

/// WLAN/Kabel/eigener Hotspot: nur LAN-Bereiche.  VPN: nur der Tailscale-Bereich 100.64/10.  Alles andere
/// (Mobilfunk, Brücken, Unbekanntes): nie.
/// WHY über die Art des Netzes statt nur über die Adresse: 100.64/10 nutzen auch Mobilfunknetze.
/// Grenze: ein fremdes VPN mit Adressen aus 100.64/10 ist von Tailscale nicht zu unterscheiden.
List<InternetAddress> allowedOwnAddresses(List<LocalInterface> interfaces, PeerPolicy policy) {
  bool usable(LocalInterface interface, InternetAddress address) => switch (interface.transport) {
    Transport.wifi ||
    Transport.ethernet ||
    Transport.hotspot => policy.kindOf(address) == AddressKind.lan,
    Transport.vpn => policy.kindOf(address) == AddressKind.tailnet,
    Transport.cellular || Transport.other => false,
  };
  final Map<String, InternetAddress> unique = <String, InternetAddress>{
    for (final LocalInterface interface in interfaces)
      if (InternetAddress.tryParse(interface.ip) case final InternetAddress address
          when usable(interface, address))
        address.address: address,
  };
  return (unique.keys.toList()..sort()).map((String ip) => unique[ip]!).toList();
}
