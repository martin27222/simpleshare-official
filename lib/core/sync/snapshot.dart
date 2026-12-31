// WHAT: Eingefrorener Zustand, auf dem `decide` entscheidet (PLAN §4 „SyncEngine").
// WHY: eingefroren: Entscheidungswerte werden EINMAL gelesen und als Objekt weitergereicht (Constitution: Erhebung ≠ Nutzung) – `decide` liest nie selbst von Platte oder Netz.

import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

/// Ergebnis der Manifest-Prüfung eines Elements auf dem Server (PROTOCOL §5).
enum ManifestStatus {
  /// Kein `manifest.bin` (Upload läuft noch oder wurde abgebrochen).
  missing,

  /// Entschlüsselt, Format ok, Absender vertraut, Signatur gültig.
  valid,

  /// Falscher Schlüssel, falsche Stelle oder verändert.
  undecryptable,

  /// Entschlüsselt, aber Inhalt ungültig.
  malformed,

  /// Absender (noch) nicht vertraut.  Wird erneut geprüft, sobald er es ist.
  unknownSender,

  /// Absender vertraut, Signatur passt nicht.
  badSignature,
}

/// Was dieses Gerät über ein Element auf dem Server weiß (ein PROPFIND + ggf. ein GET).
class RemoteItem {
  const RemoteItem({
    required this.itemId,
    required this.fetchedAt,
    required this.folderModified,
    required this.status,
    required this.manifest,
    required this.claimedSender,
    required this.manifestModified,
    required this.lastActivity,
    required this.acks,
    required this.chunks,
  });

  final String itemId;

  /// Serverzeit des Abrufs.
  final DateTime fetchedAt;

  /// Änderungszeit des Ordners, wie sie die Elementliste beim Abruf zeigte.
  final DateTime? folderModified;
  final ManifestStatus status;

  /// Nur bei [ManifestStatus.valid].
  final Manifest? manifest;

  /// Nur bei [ManifestStatus.unknownSender]: die behauptete Absender-ID.
  final String? claimedSender;
  final DateTime? manifestModified;

  /// Jüngste Änderungszeit von Ordner und Inhalt.
  final DateTime? lastActivity;

  /// Geräte, für die eine Bestätigungsdatei liegt → deren Änderungszeit.
  final Map<String, DateTime?> acks;

  /// Chunk-Nummer → Größe auf dem Server.
  final Map<int, int> chunks;

  RemoteItem withoutChunks() => RemoteItem(
    itemId: itemId,
    fetchedAt: fetchedAt,
    folderModified: folderModified,
    status: status,
    manifest: manifest,
    claimedSender: claimedSender,
    manifestModified: manifestModified,
    lastActivity: lastActivity,
    acks: acks,
    chunks: const <int, int>{},
  );
}

/// Ein gescheiterter Direkt-Versuch dieses Laufs: Verbindung kam nicht zustande oder brach ab.
typedef DirectFailure = ({String itemId, String deviceId, AddressKind kind});

/// Der Empfänger hat das Element auf dem Direktweg abgelehnt (PLAN D11) → für diesen Lauf WebDAV.
typedef DirectRefusal = ({String itemId, String deviceId});

/// Ein Empfänger eines Elements (Schlüssel für Zähler je Lauf).
typedef DirectTarget = ({String itemId, String deviceId});

/// Dem Empfänger wurde in diesem Lauf (versucht) direkt gemeldet, dass der Sender abbricht.
typedef CancelNotice = ({String itemId, String deviceId});

class SyncSnapshot {
  const SyncSnapshot({
    required this.localNow,
    required this.serverNow,
    required this.selfId,
    required this.trustedIds,
    required this.friendIds,
    required this.friendships,
    required this.remoteItems,
    required this.devicesChecked,
    required this.details,
    required this.freshDetails,
    required this.outbox,
    required this.inbox,
    required this.seen,
    required this.received,
    required this.serverReachable,
    required this.routes,
    required this.directFailed,
    required this.directRefused,
    required this.directRetries,
    required this.upgradeFailed,
    required this.cancelNotified,
    required this.skipped,
    required this.rejectedAcks,
    required this.foreground,
    required this.askAbove,
    required this.webdavMax,
    required this.uploadWait,
  });

  /// Uhr dieses Geräts.  Nur für lokale Fristen (Element noch nicht auf dem Server).
  final DateTime localNow;

  /// Geschätzte Serveruhr.  WHY: Alter auf dem Server wird gegen die Serveruhr gerechnet,
  /// weil Geräteuhren voneinander abweichen können (PROTOCOL §5).
  final DateTime serverNow;
  final String selfId;
  final Set<String> trustedIds;

  /// Freunde (PLAN D45).  Zu ihnen nur WLAN, nie Tailnet (Plan F_freunde E7).
  final Set<String> friendIds;

  /// Bestehende Freundschaften (ID des gekoppelten Geräts).  WHY eigenes Feld: ein Eingang einer
  /// entfernten Freundschaft wird verworfen, egal auf welchem Gerät entfernt wurde (Nacharbeit 5).
  final Set<String> friendships;

  /// Elemente auf dem Server → Änderungszeit des Ordners.  `null` = in diesem Lauf noch nicht gelistet.
  final Map<String, DateTime?>? remoteItems;

  /// Geräteliste wurde in diesem Lauf abgeglichen.
  final bool devicesChecked;
  final Map<String, RemoteItem> details;

  /// Elemente, deren [details] aus diesem Lauf stammen.
  final Set<String> freshDetails;
  final List<OutboxEntry> outbox;
  final List<InboxEntry> inbox;

  /// Replay-Schutz: bereits empfangene oder verworfene Elemente.
  final Set<String> seen;

  /// Teilmenge von [seen]: vollständig empfangene Elemente → Empfangszeit.
  /// WHY: nur für sie darf eine Bestätigung nachgereicht werden (verworfene werden nie bestätigt).
  final Map<String, DateTime> received;

  /// `false` = WebDAV war in diesem Lauf nicht erreichbar → nur noch Schritte ohne Server.
  final bool serverReachable;

  /// Erreichbarkeit zum Entscheidungszeitpunkt (PLAN D19): Gerät → per `hello` geprüfte Wege.
  final Map<String, List<DirectRoute>> routes;
  final Set<DirectFailure> directFailed;
  final Set<DirectRefusal> directRefused;

  /// Schon gelaufene Wiederholungsrunden je Empfänger in diesem Lauf (s. [config.directRetryPauses]).
  final Map<DirectTarget, int> directRetries;

  /// Empfänger, bei denen in diesem Lauf ein Wechsel auf einen schnelleren Weg danach scheiterte
  /// → kein weiterer Wechsel nach oben (sonst Hin und Her bei wackeligem WLAN).
  final Set<DirectTarget> upgradeFailed;
  final Set<CancelNotice> cancelNotified;

  /// Elemente, die in diesem Lauf an einem Einzelfehler gescheitert sind → erst im nächsten Lauf wieder.
  final Set<String> skipped;

  /// Bestätigungen („itemId/deviceId"), die in diesem Lauf die Prüfung nicht bestanden haben.
  final Set<String> rejectedAcks;

  /// App ist im Vordergrund (PLAN D11).
  final bool foreground;

  /// Größengrenze, die gerade gilt (PLAN D9): ohne WLAN ab dieser Größe erst nach Rückfrage.
  /// `null` = keine Grenze (WLAN bzw. ungetaktetes Netz).
  final int? askAbove;

  /// Größere eigene Elemente gehen nie auf WebDAV, nur direkt (PLAN D8).
  final int webdavMax;

  /// Wie lange eine eigene Datei auf ihren Upload warten darf (Einstellung, D29).
  final Duration uploadWait;
}
