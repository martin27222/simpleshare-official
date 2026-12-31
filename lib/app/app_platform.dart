// WHAT: Alles, was die laufende App zusätzlich zu `PlatformPort` vom Betriebssystem braucht: Speicherorte, Auswahl-Dialoge, Zwischenablage lesen, Absichten des Systems (Teilen, Kachel, Tipp auf eine Benachrichtigung).
// WHY: getrennt von `PlatformPort`: der Knoten (Sync, Zustellen) braucht davon nichts.

import 'dart:io';

import 'package:simpleshare/app/intake.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';

/// Was ein Tipp auf einen Hinweis auslöst.
enum NoticeAction { open, copy, devices, choosePlace }

NoticeAction noticeAction(Notice notice) => switch (notice) {
  CopyOffered() => NoticeAction.copy,
  DeviceWaiting() => NoticeAction.devices,
  PlaceRequested() => NoticeAction.choosePlace,
  // „Herunterladen": Öffnen genügt – bei offener App wird von selbst geladen (PLAN D11).
  // „Trotzdem senden": Knopf in der App (zeigt Größe und Weg).
  // „Annehmen“: die App zeigt die Frage beim Öffnen (Liste der Übertragungen).
  ItemsSaved() ||
  DownloadOffered() ||
  TextCopied() ||
  SaveFailed() ||
  LargeWaiting() ||
  FriendItemWaiting() ||
  LinkTampered() => NoticeAction.open,
};

/// Element, auf das sich ein Hinweis bezieht (nur bei „Kopieren" und „Speicherort wählen").
String? noticeItemId(Notice notice) => switch (notice) {
  CopyOffered(:final String itemId) || PlaceRequested(:final String itemId) => itemId,
  ItemsSaved() ||
  DownloadOffered() ||
  TextCopied() ||
  SaveFailed() ||
  DeviceWaiting() ||
  LargeWaiting() ||
  FriendItemWaiting() ||
  LinkTampered() => null,
};

sealed class PlatformIntent {
  const PlatformIntent();
}

/// Etwas wurde mit der App geteilt.  [shortcutDeviceId] = Gerät direkt im Teilen-Dialog gewählt.
final class ShareIntent extends PlatformIntent {
  const ShareIntent(this.shared, {required this.shortcutDeviceId});

  final Shared shared;
  final String? shortcutDeviceId;
}

/// Kachel „Zwischenablage senden" (PLAN D28).
final class ClipboardIntent extends PlatformIntent {
  const ClipboardIntent();
}

/// Tipp auf eine Benachrichtigung.
final class NoticeIntent extends PlatformIntent {
  const NoticeIntent(this.action, {required this.itemId});

  final NoticeAction action;
  final String? itemId;
}

class PickedFolder {
  const PickedFolder({required this.folder, required this.label});

  /// Kennung für `AppSettings.targetFolder`.
  final String folder;

  /// Anzeigename.
  final String label;
}

/// Warum der App-Hotspot nicht startet (H6).  Werte wie Androids `LocalOnlyHotspotCallback`
/// plus fehlendes Recht und „gibt es hier nicht".
enum HotspotError {
  unsupported,
  permissionDenied,
  incompatibleMode,
  noChannel,
  tetheringDisallowed,
  generic,
}

sealed class HotspotStart {
  const HotspotStart();
}

/// App-Hotspot läuft (H1).  Netzname und Passwort für den WLAN-QR-Code (H2).
final class HotspotUp extends HotspotStart {
  const HotspotUp({required this.ssid, required this.passphrase});

  final String ssid;
  final String passphrase;
}

final class HotspotDown extends HotspotStart {
  const HotspotDown(this.error);

  final HotspotError error;
}

/// Antwort auf die Frage nach dem Standort-Recht.  [blocked] = das System fragt nicht mehr
/// (früher abgelehnt); nur die Systemeinstellung hilft.
enum WifiPermission { granted, denied, blocked }

abstract interface class AppPlatform implements PlatformPort {
  DevicePlatform get kind;

  SecretStore get secrets;

  /// App-Datenordner dieses Geräts bzw. Profils.
  Future<Directory> dataDir();

  /// Vorschlag für den Gerätenamen (PLAN D25).
  Future<String> deviceName();

  /// `null` = abgebrochen.
  Future<List<IncomingFile>?> pickFiles();

  /// `null` = abgebrochen.  [initial] = Ordner, in dem die Auswahl startet (falls die Plattform
  /// das kann); `null` = Standard der Plattform.
  Future<PickedFolder?> pickFolder({String? initial});

  /// `null` = leer oder nicht lesbar.  Nur mit sichtbarem Fenster (PLAN D28).
  Future<Shared?> readClipboard();

  Future<void> requestNotifications();

  /// Teilen-Dialog des Systems mit [text].  Nur Android (`AppController.canShareLinks`).
  Future<void> shareText(String text);

  /// Nach dem Senden aus dem Teilen-Dialog zurück zur vorherigen App.
  Future<void> leave();

  /// Holt das Fenster nach vorn, wenn die App ohne sichtbares Fenster läuft (macOS: Menüleiste,
  /// Tastenkürzel).  WHY: die Empfängerliste braucht ein Fenster (PLAN D6, D15).
  Future<void> showApp();

  /// Bittet das System um einen baldigen Hintergrund-Abruf.
  /// WHY: verlässt der Nutzer die App mitten im Senden, hält Android den Prozess sonst an.
  Future<void> continueInBackground();

  /// Öffnet einen eigenen WLAN-Hotspot ohne Internet (Android: Local-only-Hotspot, H1).  Fragt
  /// dafür ggf. nach dem Recht „Geräte in der Nähe".  Andere Plattformen: [HotspotError.unsupported].
  Future<HotspotStart> startHotspot();

  /// Schließt den eigenen Hotspot; ohne laufenden Hotspot wirkungslos.
  Future<void> stopHotspot();

  /// WLAN-Schnellmenü des Systems (H6: Gerät kann WLAN und Hotspot nicht zugleich).
  Future<void> openWifiSettings();

  /// Fragt nach dem Recht, den Namen des WLANs zu lesen (PLAN D27; Android und macOS: Standort).
  /// Eine Erteilung meldet die Plattform zusätzlich als Netz-Änderung.
  Future<WifiPermission> allowWifiName();

  /// Rechte der App in den Systemeinstellungen (nach [WifiPermission.blocked]).
  Future<void> openPermissionSettings();

  /// Standort-Einstellung des Systems (Standort ist aus → Name des WLANs nicht lesbar).
  Future<void> openLocationSettings();

  /// Lesbarer Netz-Befund (Schnittstellen, Adressen) für die Fehleranzeige; andere Plattformen: leer.
  /// WHY: wie Android den App-Hotspot meldet, lässt sich nur auf dem Gerät prüfen.
  Future<String> networkDiagnosis();

  Stream<PlatformIntent> get intents;

  /// [run] wird gerufen, wenn das System einen Hintergrund-Abruf anstößt (PLAN D10).
  void onBackgroundSync(Future<void> Function() run);

  /// Ab jetzt nimmt die App Absichten und Hintergrund-Abrufe entgegen.
  Future<void> ready();
}
