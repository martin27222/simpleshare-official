// WHAT: Was die App-Logik vom Betriebssystem braucht – als Schnittstelle (Android in P2, macOS/Linux später).
// WHY: die Plattform führt nur aus (Constitution: Entscheiden ≠ Ausführen); Tests setzen einen Nachbau ein und prüfen so die ganze Logik ohne Gerät.

import 'dart:io';

import 'package:simpleshare/app/network.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/sync/decide.dart';

/// Wohin ein empfangenes Element gespeichert wird (PLAN D11, D31).
sealed class SaveTarget {
  const SaveTarget();
}

final class SaveToDownloads extends SaveTarget {
  const SaveToDownloads();
}

/// Vom Nutzer gewählter Ordner; [folder] ist die Kennung, die die Plattform bei der Auswahl lieferte.
final class SaveToFolder extends SaveTarget {
  const SaveToFolder(this.folder);

  final String folder;
}

final class SaveToGallery extends SaveTarget {
  const SaveToGallery();
}

/// Ein Hinweis an den Nutzer – ohne Inhalt und ohne Dateinamen (PLAN D5).
/// [key] ersetzt einen früheren Hinweis mit demselben Schlüssel (PLAN D30: ein Hinweis je Stapel).
sealed class Notice {
  const Notice(this.key);

  final String key;
}

/// Gespeichert.  [count] = Elemente desselben Stapels bisher.
final class ItemsSaved extends Notice {
  const ItemsSaved(super.key, {required this.sender, required this.kind, required this.count});

  final String sender;
  final ItemKind kind;
  final int count;
}

/// Liegt bereit, wird aber nicht von selbst geladen → „Herunterladen" (PLAN D11).
final class DownloadOffered extends Notice {
  const DownloadOffered(super.key, {required this.sender, required this.kind, required this.count});

  final String sender;
  final ItemKind kind;
  final int count;
}

/// „Text von Mac kopiert" (PLAN D12).
final class TextCopied extends Notice {
  const TextCopied(super.key, {required this.sender});

  final String sender;
}

/// Zwischenablage-Element wartet auf „Kopieren" (PLAN D12).
final class CopyOffered extends Notice {
  const CopyOffered(super.key, {required this.itemId, required this.sender, required this.kind});

  final String itemId;
  final String sender;
  final ItemKind kind;
}

/// Speicherort wird erfragt (Einstellung „Immer fragen").  [itemId] = ein Element des Stapels.
final class PlaceRequested extends Notice {
  const PlaceRequested(
    super.key, {
    required this.itemId,
    required this.sender,
    required this.kind,
    required this.count,
  });

  final String itemId;
  final String sender;
  final ItemKind kind;
  final int count;
}

/// Ein Freund schickt etwas; wartet auf „Annehmen“ (Plan F_freunde E10).  [size] in Bytes.
final class FriendItemWaiting extends Notice {
  const FriendItemWaiting(
    super.key, {
    required this.itemId,
    required this.sender,
    required this.kind,
    required this.size,
  });

  final String itemId;
  final String sender;
  final ItemKind kind;
  final int size;
}

/// Speichern ist gescheitert; wird beim nächsten Abruf erneut versucht.
final class SaveFailed extends Notice {
  const SaveFailed(super.key, {required this.sender});

  final String sender;
}

/// Großes eigenes Element wartet ohne WLAN auf „trotzdem senden" (PLAN D9).
final class LargeWaiting extends Notice {
  const LargeWaiting(super.key, {required this.way});

  final HeldWay way;
}

/// Neues Gerät wartet auf „zulassen?" (PLAN D3).
final class DeviceWaiting extends Notice {
  const DeviceWaiting(super.key, {required this.name});

  final String name;
}

/// Die Entschlüsselungsseite eines eigenen Links lag verändert auf dem Server; der Link wurde
/// widerrufen (PLAN_PUBLIC_LINKS L16).
final class LinkTampered extends Notice {
  const LinkTampered(super.key, {required this.count});

  final int count;
}

/// Bereits entschiedene Hintergrund-Aufträge an das System (PLAN D10, D27).
class BackgroundPlan {
  const BackgroundPlan({
    required this.pollMinutes,
    required this.receiveService,
    required this.readsWifiName,
  }) : assert(!readsWifiName || receiveService);

  /// Abruf im Hintergrund alle so viele Minuten.  `null` = keiner.
  final int? pollMinutes;

  /// Vordergrunddienst, der den Empfang am Leben hält.
  final bool receiveService;

  /// Der Dienst liest im Hintergrund den Namen des WLANs (PLAN D27, „In vertrauten WLANs").
  /// Android: Dienst zusätzlich als Art „Standort", sonst schwärzt das System den Namen.
  final bool readsWifiName;

  @override
  bool operator ==(Object other) =>
      other is BackgroundPlan &&
      other.pollMinutes == pollMinutes &&
      other.receiveService == receiveService &&
      other.readsWifiName == readsWifiName;

  @override
  int get hashCode => Object.hash(pollMinutes, receiveService, readsWifiName);
}

/// Ein Gerät als Ziel im Teilen-Dialog des Systems (PLAN D34).
class ShareTarget {
  const ShareTarget({required this.deviceId, required this.name});

  final String deviceId;
  final String name;
}

abstract interface class PlatformPort {
  /// Legt [data] unter [name] im Ziel ab.  Bei Namensgleichheit wählt die Plattform einen freien Namen.
  Future<void> saveFile(
    File data, {
    required String name,
    required String mime,
    required SaveTarget target,
  });

  Future<void> setClipboardText(String text);

  /// Die Plattform hält eine eigene Kopie von [data]; die Datei darf danach gelöscht werden.
  Future<void> setClipboardImage(File data, {required String mime});

  /// Zwischenablage nach [after] leeren (PLAN D29).  Ein neuer Auftrag ersetzt den alten.
  Future<void> scheduleClipboardClear(Duration after);

  /// Als Benachrichtigung des Systems zeigen.
  Future<void> showNotice(Notice notice);

  Future<void> cancelNotice(String key);

  Future<NetworkFacts> network();

  /// Meldet jede Änderung an Netz oder Adressen.
  Stream<void> get networkChanges;

  Future<void> applyBackground(BackgroundPlan plan);

  Future<void> setShareTargets(List<ShareTarget> targets);
}
