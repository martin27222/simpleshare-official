// WHAT: Was jetzt laufen soll: Empfangs-Port, Abruf-Takt, Hintergrund-Aufträge, Größengrenze (PLAN D9, D10, D26, D27).
// WHY: eine reine Funktion über EINEN Stand: Einstellungen, Netz und „App offen" werden einmal gelesen; der Knoten gleicht danach nur noch Ist und Soll ab.

import 'dart:io';

import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/wifi_trust.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/own_addresses.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/sync/scheduler.dart';

class RunPlan {
  const RunPlan({
    required this.bindAddresses,
    required this.ownAddresses,
    required this.pollEvery,
    required this.background,
    required this.askAbove,
    required this.webdavMax,
    required this.recheckAt,
  });

  /// Hier ist der Empfangs-Port offen.  Leer = kein Direktempfang.
  final List<InternetAddress> bindAddresses;

  /// Eigene Adressen, über die der Direktweg überhaupt läuft (auch beim Senden und Suchen).
  final List<InternetAddress> ownAddresses;

  /// Abruf-Takt, den die App selbst hält.  `null` = kein eigener Timer.
  final Duration? pollEvery;

  /// Was das System im Hintergrund übernimmt.
  final BackgroundPlan background;

  /// Größengrenze, die gerade gilt (PLAN D9); `null` = keine (WLAN bzw. ungetaktetes Netz).
  final int? askAbove;

  /// Höchstgröße über WebDAV (PLAN D8).
  final int webdavMax;

  /// Dann endet der Nachlauf nach dem Schließen → neu abgleichen.  `null` = keiner läuft.
  final DateTime? recheckAt;
}

RunPlan runPlan({
  required AppSettings settings,
  required NetworkFacts network,
  required PeerPolicy policy,
  required DevicePlatform platform,
  required bool appOpen,
  required DateTime? closedAt,
  required DateTime now,
}) {
  final bool android = platform == DevicePlatform.android;
  final DateTime? graceEnd = switch (closedAt) {
    null => null,
    final DateTime at => at.add(Duration(seconds: settings.backgroundGraceSeconds)),
  };
  final bool graceRunning = !appOpen && graceEnd != null && now.isBefore(graceEnd);
  // WHY nur der Port: Abruf-Takt und Hintergrund-Aufträge folgen sofort dem echten Zustand.
  final List<InternetAddress> own = allowedOwnAddresses(network.interfaces, policy);
  final Set<String> lanInBackground = _lanInBackground(network.interfaces, settings);
  // Android: bei geschlossener App ruft das System ab (die App hält dann keinen Timer am Leben).
  final bool ownTimer = !android || appOpen;
  final bool receiveService = android && _receivesInBackground(settings);
  return RunPlan(
    bindAddresses: own
        .where(
          (InternetAddress a) =>
              settings.directReceive &&
              (appOpen ||
                  graceRunning ||
                  switch (policy.kindOf(a) ??
                      (throw StateError('Eigene Adresse ohne Art: ${a.address}'))) {
                    AddressKind.lan => lanInBackground.contains(a.address),
                    AddressKind.tailnet => settings.backgroundTailnet,
                  }),
        )
        .toList(),
    ownAddresses: own,
    pollEvery: ownTimer
        ? pollDelay(platform: platform, appOpen: appOpen, intervalMinutes: settings.pollMinutes)
        : null,
    background: BackgroundPlan(
      pollMinutes: android ? settings.pollMinutes : null,
      receiveService: receiveService,
      readsWifiName: receiveService && settings.backgroundWifi == WifiBackground.trusted,
    ),
    askAbove: network.metered ? settings.largeAskBytes : null,
    webdavMax: settings.webdavMaxBytes,
    recheckAt: graceRunning ? graceEnd : null,
  );
}

/// Eigene LAN-Adressen (normalisiert wie [InternetAddress.address]), an denen der Port bei
/// geschlossener App offen ist (PLAN D27).  Gilt für alle Plattformen gleich.
/// WHY alle Einträge einer Adresse: gebunden wird je Adresse; meldet eine zweite Schnittstelle
/// dieselbe, muss auch sie offen sein dürfen.
Set<String> _lanInBackground(List<LocalInterface> interfaces, AppSettings settings) {
  final Map<String, bool> open = <String, bool>{};
  for (final LocalInterface interface in interfaces) {
    if (InternetAddress.tryParse(interface.ip) case final InternetAddress address) {
      open[address.address] =
          (open[address.address] ?? true) && backgroundOnLan(interface, settings);
    }
  }
  return open.entries
      .where((MapEntry<String, bool> e) => e.value)
      .map((MapEntry<String, bool> e) => e.key)
      .toSet();
}

/// Ist der Port an dieser WLAN-/Kabel-/Hotspot-Schnittstelle bei geschlossener App offen?
/// „In vertrauten WLANs": nur ein vertrautes WLAN mit lesbarem Namen und der eigene Hotspot, wenn
/// eingeschaltet; Kabel nie.  WHY im Zweifel zu: Name nicht lesbar oder Sicherung unbekannt ist
/// von einem fremden WLAN nicht zu unterscheiden.
bool backgroundOnLan(LocalInterface interface, AppSettings settings) =>
    switch (settings.backgroundWifi) {
      WifiBackground.never => false,
      WifiBackground.always => true,
      WifiBackground.trusted => switch (interface.transport) {
        Transport.wifi => switch (interface.wifi) {
          final KnownWifi wifi => isTrusted(wifi, settings.trustedWifis),
          UnreadableWifi() || null => false,
        },
        Transport.hotspot => settings.trustOwnHotspot,
        Transport.ethernet || Transport.vpn || Transport.cellular || Transport.other => false,
      },
    };

/// Android: der Empfangsdienst läuft, sobald irgendein Netz im Hintergrund empfangen soll.
/// WHY auch ohne passendes Netz gerade: er bindet neu, sobald es auftaucht.
bool _receivesInBackground(AppSettings settings) =>
    settings.directReceive &&
    (settings.backgroundWifi != WifiBackground.never || settings.backgroundTailnet);
