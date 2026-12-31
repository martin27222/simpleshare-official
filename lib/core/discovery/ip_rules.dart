// WHAT: Welche Adressen der Direktweg überhaupt anfasst (PLAN D26, PROTOCOL §6 Regel 1, §7).
// WHY: rein und an einer Stelle: Server (wen lasse ich herein), Client (wen spreche ich an) und Scan (wo suche ich) müssen dieselbe Grenze ziehen – nie eine öffentliche Adresse.  Nur IPv4.
// IPv6 ist noch nicht umgesetzt und gilt deshalb überall als „nicht erlaubt".

import 'dart:io';

import 'package:simpleshare/core/protocol/models.dart';

enum IpClass {
  /// 10/8, 172.16/12, 192.168/16.
  lan,

  /// 100.64/10: Tailscale.  Unverifiziert (PLAN R11): Mobilfunknetze nutzen denselben Bereich.
  tailnet,

  /// 169.254/16.
  linkLocal,

  /// 127/8.
  loopback,

  /// Öffentlich oder IPv6.
  other,
}

IpClass classifyIp(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) {
    return IpClass.other;
  }
  final List<int> b = address.rawAddress;
  if (b[0] == 127) {
    return IpClass.loopback;
  }
  if (b[0] == 10 || (b[0] == 172 && (b[1] & 0xf0) == 16) || (b[0] == 192 && b[1] == 168)) {
    return IpClass.lan;
  }
  if (b[0] == 100 && (b[1] & 0xc0) == 64) {
    return IpClass.tailnet;
  }
  if (b[0] == 169 && b[1] == 254) {
    return IpClass.linkLocal;
  }
  return IpClass.other;
}

/// Was der Nutzer in den Geräte-Einstellungen eingibt (PLAN D23).
sealed class AddressInput {
  const AddressInput();
}

/// Genau eine Adresse, z. B. `192.168.1.20`.
final class SingleAddress extends AddressInput {
  const SingleAddress(this.ip, this.kind);

  final String ip;
  final AddressKind kind;
}

/// Letzte Stelle unbekannt, z. B. `192.168.1.*` → diese 254 Adressen durchsuchen.
/// Nur LAN: Tailnet-Adressen sind fest und in der Tailscale-App ablesbar (PROTOCOL §7: nie Tailnet
/// durchsuchen).
final class AddressRange extends AddressInput {
  const AddressRange(this.prefix);

  /// Die ersten drei Stellen, z. B. `192.168.1`.
  final String prefix;

  /// Eine Adresse aus dem Bereich – reicht für [PeerPolicy.scanTargets].
  String get seed => '$prefix.1';
}

class PeerPolicy {
  const PeerPolicy({required this.allowLoopback});

  /// WHY einstellbar: zwei Instanzen auf einem Rechner (Tests) sprechen über 127.0.0.1.
  /// Im Betrieb `false`: von dort käme nur eine andere App desselben Geräts.
  final bool allowLoopback;

  /// Art des Wegs zu dieser Adresse; `null` = wird nie angesprochen und nie hereingelassen.
  AddressKind? kindOf(InternetAddress address) => switch (classifyIp(address)) {
    IpClass.lan || IpClass.linkLocal => AddressKind.lan,
    IpClass.tailnet => AddressKind.tailnet,
    IpClass.loopback => allowLoopback ? AddressKind.lan : null,
    IpClass.other => null,
  };

  bool allows(InternetAddress address) => kindOf(address) != null;

  /// Lauscht eine der eigenen Adressen [bound] auf dem Weg (LAN/Tailnet), über den [remote] kommt?
  /// WHY Art statt eigener Adresse: der HTTP-Server nennt die eigene Adresse einer Verbindung
  /// nicht; aus dem LAN erreicht man nur LAN-Adressen, aus dem Tailnet nur Tailnet-Adressen.
  bool listensFor(String remote, Iterable<String> bound) {
    final AddressKind? kind = kindOfText(remote);
    return kind != null && bound.any((String own) => kindOfText(own) == kind);
  }

  /// Wie [kindOf], für Text aus fremder Hand (Adressbuch, Einstellungen).
  AddressKind? kindOfText(String ip) => switch (InternetAddress.tryParse(ip)) {
    null => null,
    final InternetAddress address => kindOf(address),
  };

  /// Liest eine Eingabe des Nutzers.  `null` = keine erlaubte Adresse und kein erlaubter Bereich.
  AddressInput? parseInput(String text) {
    final String trimmed = text.trim();
    if (trimmed.endsWith('.*')) {
      final String prefix = trimmed.substring(0, trimmed.length - 2);
      final InternetAddress? seed = InternetAddress.tryParse('$prefix.1');
      final bool threeParts = prefix.split('.').length == 3;
      return threeParts && seed != null && _scannable(seed) ? AddressRange(prefix) : null;
    }
    return switch (kindOfText(trimmed)) {
      null => null,
      final AddressKind kind => SingleAddress(trimmed, kind),
    };
  }

  /// Darf das /24-Netz dieser Adresse durchsucht werden?  Nur echte LAN-Bereiche –
  /// nie Tailnet, nie öffentlich (PROTOCOL §7).
  bool _scannable(InternetAddress address) => switch (classifyIp(address)) {
    IpClass.lan => true,
    IpClass.loopback => allowLoopback,
    IpClass.tailnet || IpClass.linkLocal || IpClass.other => false,
  };

  /// Die 254 Adressen jedes /24-Netzes der [seeds], ohne [exclude] und ohne Doppelte.
  List<String> scanTargets(Iterable<String> seeds, {Set<String> exclude = const <String>{}}) {
    final Set<String> prefixes = seeds
        .map(InternetAddress.tryParse)
        .nonNulls
        .where(_scannable)
        .map((InternetAddress a) => a.rawAddress.take(3).join('.'))
        .toSet();
    return <String>[
      for (final String prefix in prefixes)
        for (int host = 1; host <= 254; host++)
          if (!exclude.contains('$prefix.$host')) '$prefix.$host',
    ];
  }
}
