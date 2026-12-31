// WHAT: Netzweg für „Mit Person in der Nähe teilen" (PLAN D42): an welcher eigenen Adresse die Seite lauscht und wer sie erreichen darf.
// WHY: ein Typ für WLAN und Hotspot: Server, Bildschirm und Ablauf sind für beide Wege identisch; nur die Wahl der Adresse unterscheidet sich (rein, hier).

import 'dart:io';

import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/protocol/models.dart';

/// Weg 1 = aktuelles WLAN/Ethernet, Weg 2 = eigener App-Hotspot.
enum NetWay { wifi, hotspot }

class NetPath {
  NetPath({required this.way, required this.address, required this.prefixLength}) {
    if (address.type != InternetAddressType.IPv4) {
      throw ArgumentError.value(address.address, 'address', 'nur IPv4');
    }
    if (prefixLength < 1 || prefixLength > 32) {
      throw ArgumentError.value(prefixLength, 'prefixLength', 'muss 1–32 sein');
    }
  }

  final NetWay way;
  final InternetAddress address;

  /// Länge des Netzanteils der eigenen Adresse (z. B. 24 für 192.168.1.0/24).
  final int prefixLength;

  /// Liegt [remote] im selben Netz wie die eigene Adresse?  WHY: das Handy leitet ggf. von anderen
  /// eigenen Netzen weiter; die andere Person ist immer im Netz der gebundenen Schnittstelle.
  bool contains(InternetAddress remote) {
    if (remote.type != InternetAddressType.IPv4) {
      return false;
    }
    final int mask = prefixLength == 32
        ? 0xffffffff
        : (0xffffffff << (32 - prefixLength)) & 0xffffffff;
    return (_u32(address) & mask) == (_u32(remote) & mask);
  }

  static int _u32(InternetAddress a) {
    final List<int> b = a.rawAddress;
    return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
  }
}

/// Weg 1: WLAN vor Ethernet, sonst die erste passende Schnittstelle (Reihenfolge der Plattform).
/// Nie Mobilfunk, VPN (auch nicht Tailscale), Hotspot oder Unbekanntes; nur LAN-Adressen mit
/// bekannter Präfixlänge.  `null` = kein passendes Netz → Weg 2.
NetPath? wifiPath(List<LocalInterface> interfaces, PeerPolicy policy) {
  NetPath? first(Transport transport) => interfaces
      .where((LocalInterface i) => i.transport == transport)
      .map((LocalInterface i) => _path(NetWay.wifi, i, policy))
      .whereType<NetPath>()
      .firstOrNull;
  return _wifiTransports.map(first).whereType<NetPath>().firstOrNull;
}

/// Weg 1 in dieser Rangfolge.
const List<Transport> _wifiTransports = <Transport>[Transport.wifi, Transport.ethernet];

/// Weg 2: der eben geöffnete App-Hotspot = die Hotspot-Schnittstelle, die in [after] neu ist.
/// WHY Vergleich statt „irgendein Hotspot": ein laufender System-Hotspot (festes Passwort, nur
/// eigene Geräte) darf die Seite nie zeigen.  Mehrere neue: die kleinste Adresse (stabil).
NetPath? appHotspotPath(
  List<LocalInterface> before,
  List<LocalInterface> after,
  PeerPolicy policy,
) {
  final Set<String> old = before
      .where((LocalInterface i) => i.transport == Transport.hotspot)
      .map((LocalInterface i) => i.ip)
      .toSet();
  final List<LocalInterface> fresh =
      after
          .where((LocalInterface i) => i.transport == Transport.hotspot && !old.contains(i.ip))
          .toList()
        ..sort((LocalInterface a, LocalInterface b) => a.ip.compareTo(b.ip));
  return fresh
      .map((LocalInterface i) => _path(NetWay.hotspot, i, policy))
      .whereType<NetPath>()
      .firstOrNull;
}

/// Ist der Weg in [now] noch da (gleiche Adresse, passende Art)?
bool pathStillUp(NetPath path, List<LocalInterface> now) {
  final Set<Transport> kinds = switch (path.way) {
    NetWay.wifi => _wifiTransports.toSet(),
    NetWay.hotspot => const <Transport>{Transport.hotspot},
  };
  return now.any((LocalInterface i) => i.ip == path.address.address && kinds.contains(i.transport));
}

NetPath? _path(NetWay way, LocalInterface i, PeerPolicy policy) {
  final InternetAddress? address = InternetAddress.tryParse(i.ip);
  final int? prefix = i.prefixLength;
  if (address == null ||
      prefix == null ||
      address.type != InternetAddressType.IPv4 ||
      policy.kindOf(address) != AddressKind.lan ||
      prefix < 1 ||
      prefix > 32) {
    return null;
  }
  return NetPath(way: way, address: address, prefixLength: prefix);
}
