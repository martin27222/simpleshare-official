// WHAT: Vertraute WLANs (PLAN D27): welche WLANs der Nutzer eingetragen hat und ob das aktuelle dazu zählt.
// WHY: Name + Art der Sicherung statt Name allein: ein fremdes offenes WLAN gleichen Namens („Evil Twin") zählt so nie; wer das vertraute nachbaut, braucht dessen Passwort.
// Verworfen: BSSID (Kennung des Senders) – frei fälschbar und je Sender verschieden (Mesh, 2,4/5 GHz).

import 'dart:convert';

import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/json_read.dart';

/// Ein vertrautes WLAN.  [security] `null` = von Hand eingetragen: gilt für jedes WLAN dieses
/// Namens mit Passwort oder Anmeldung ([canTrust]).
class TrustedWifi {
  const TrustedWifi({required this.ssid, required this.security})
    : assert(
        security == null ||
            security == WifiSecurity.personal ||
            security == WifiSecurity.enterprise,
      );

  factory TrustedWifi.fromJson(Map<String, Object?> json) {
    final String? security = readOptional<String>(json, 'security');
    final WifiSecurity? parsed = switch (security) {
      null => null,
      _ => readEnum(json, 'security', WifiSecurity.values),
    };
    if (parsed != null && !canTrust(parsed)) {
      throw const FormatException('Feld "security": nicht vertraubar');
    }
    return TrustedWifi(ssid: checkWifiName(readField<String>(json, 'ssid')), security: parsed);
  }

  final String ssid;
  final WifiSecurity? security;

  Map<String, Object?> toJson() => <String, Object?>{'ssid': ssid, 'security': security?.name};

  @override
  bool operator ==(Object other) =>
      other is TrustedWifi && other.ssid == ssid && other.security == security;

  @override
  int get hashCode => Object.hash(ssid, security);
}

/// Nur ein WLAN mit Passwort oder Anmeldung je Nutzer lässt sich vertrauen.  Offen, OWE (ohne
/// Passwort), WEP (in Minuten zu knacken) und Unbekanntes nie.
bool canTrust(WifiSecurity security) => switch (security) {
  WifiSecurity.personal || WifiSecurity.enterprise => true,
  WifiSecurity.open || WifiSecurity.owe || WifiSecurity.wep || WifiSecurity.unknown => false,
};

bool isTrusted(KnownWifi wifi, List<TrustedWifi> trusted) =>
    canTrust(wifi.security) &&
    trusted.any(
      (TrustedWifi t) => t.ssid == wifi.ssid && (t.security == null || t.security == wifi.security),
    );

/// Das WLAN, über das dieses Gerät gerade läuft (erste WLAN-Schnittstelle); `null` = keins.
/// WHY die erste: die Oberfläche bietet EIN WLAN zum Vertrauen an; entschieden wird ohnehin je
/// Schnittstelle (`plan.dart`).
WifiName? currentWifi(NetworkFacts network) {
  final Iterable<LocalInterface> wifi = network.interfaces.where(
    (LocalInterface i) => i.transport == Transport.wifi,
  );
  return wifi.isEmpty ? null : (wifi.first.wifi ?? const UnreadableWifi(WifiUnreadable.unknown));
}

/// Neue Liste mit [wifi] (genau diese Sicherung).  Wirft, wenn es nicht vertraubar ist.
List<TrustedWifi> withTrusted(List<TrustedWifi> trusted, KnownWifi wifi) {
  if (!canTrust(wifi.security)) {
    throw ArgumentError('WLAN ohne Passwort ist nicht vertraubar');
  }
  return withTrustedEntry(
    trusted,
    TrustedWifi(ssid: checkWifiName(wifi.ssid), security: wifi.security),
  );
}

/// Neue Liste mit einem von Hand eingegebenen Namen (gilt für jede Sicherung mit Passwort).
/// Wirft [FormatException] bei leerem oder zu langem Namen.
List<TrustedWifi> withTrustedName(List<TrustedWifi> trusted, String name) =>
    withTrustedEntry(trusted, TrustedWifi(ssid: typedWifiName(name), security: null));

List<TrustedWifi> withoutTrusted(List<TrustedWifi> trusted, TrustedWifi wifi) =>
    trusted.where((TrustedWifi t) => t != wifi).toList();

/// Neue Liste mit [wifi] (auch „Rückgängig" nach dem Entfernen); schon enthalten = unverändert.
List<TrustedWifi> withTrustedEntry(List<TrustedWifi> trusted, TrustedWifi wifi) {
  if (trusted.contains(wifi)) {
    return trusted;
  }
  if (trusted.length >= config.trustedWifiMax) {
    throw const FormatException('Zu viele vertraute WLANs');
  }
  return <TrustedWifi>[...trusted, wifi];
}

/// Von Hand eingegebener Name: ohne Leerzeichen am Rand, dann wie [checkWifiName].
/// WHY kürzen: ein versehentliches Leerzeichen ist häufiger als ein WLAN-Name, der damit beginnt.
String typedWifiName(String typed) => checkWifiName(typed.trim());

/// 1–32 Bytes UTF-8 (IEEE 802.11).
String checkWifiName(String name) {
  final int bytes = utf8.encode(name).length;
  if (bytes == 0 || bytes > config.wifiNameMaxBytes) {
    throw const FormatException('WLAN-Name ungültig');
  }
  return name;
}

/// Was die Oberfläche zum aktuellen WLAN zeigt (Knopf „vertrauen", Hinweis, Grund).
sealed class WifiStatus {
  const WifiStatus();
}

final class NoWifi extends WifiStatus {
  const NoWifi();
}

/// Lässt sich mit einem Tipp vertrauen.
final class WifiTrustable extends WifiStatus {
  const WifiTrustable(this.wifi);

  final KnownWifi wifi;
}

final class WifiTrusted extends WifiStatus {
  const WifiTrusted(this.wifi);

  final KnownWifi wifi;
}

/// Offen, OWE, WEP oder unbekannte Sicherung.
final class WifiNotTrustable extends WifiStatus {
  const WifiNotTrustable(this.wifi);

  final KnownWifi wifi;
}

final class WifiNameUnreadable extends WifiStatus {
  const WifiNameUnreadable(this.reason);

  final WifiUnreadable reason;
}

WifiStatus wifiStatus(WifiName? current, List<TrustedWifi> trusted) => switch (current) {
  null => const NoWifi(),
  UnreadableWifi(:final WifiUnreadable reason) => WifiNameUnreadable(reason),
  final KnownWifi wifi when !canTrust(wifi.security) => WifiNotTrustable(wifi),
  final KnownWifi wifi when isTrusted(wifi, trusted) => WifiTrusted(wifi),
  final KnownWifi wifi => WifiTrustable(wifi),
};
