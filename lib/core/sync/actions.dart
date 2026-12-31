// WHAT: Die Schritte, die `decide` anordnen kann.  Jeder trägt alle entschiedenen Werte in sich.
// WHY: der Ausführer entscheidet nichts mehr (Constitution: Entscheiden ≠ Ausführen).

import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/store/models.dart';

sealed class SyncAction {
  const SyncAction();

  /// Betroffenes Element; `null` bei Schritten, die den ganzen Lauf betreffen.
  String? get itemId;
}

/// Elementliste vom Server holen (PROPFIND `items/`).
final class FetchListing extends SyncAction {
  const FetchListing();

  @override
  String? get itemId => null;

  @override
  String toString() => 'FetchListing';
}

/// Geräteliste abgleichen und Vertrauen fortschreiben.
final class RefreshDevices extends SyncAction {
  const RefreshDevices();

  @override
  String? get itemId => null;

  @override
  String toString() => 'RefreshDevices';
}

sealed class ItemAction extends SyncAction {
  const ItemAction(this.id);

  final String id;

  @override
  String get itemId => id;
}

/// Ordner eines Elements lesen und das Manifest prüfen.
final class FetchItemDetail extends ItemAction {
  const FetchItemDetail(super.id);

  @override
  String toString() => 'FetchItemDetail($id)';
}

/// Empfänger festschreiben, Prüfsumme rechnen, Schlüssel erzeugen.
final class PrepareOutbox extends ItemAction {
  const PrepareOutbox(super.id);

  @override
  String toString() => 'PrepareOutbox($id)';
}

/// Chunks und Manifest auf WebDAV legen (fortsetzbar).
final class UploadItem extends ItemAction {
  const UploadItem(super.id);

  @override
  String toString() => 'UploadItem($id)';
}

/// Element direkt an ein Gerät übertragen (PLAN D19).  Der Weg ist entschieden.
final class SendDirect extends ItemAction {
  const SendDirect(super.id, this.deviceId, this.route);

  final String deviceId;
  final DirectRoute route;

  @override
  String toString() => 'SendDirect($id, $deviceId, $route)';
}

/// Nach [pause] die gescheiterten direkten Wege zu [deviceId] neu prüfen und eine weitere Runde
/// WLAN → Tailnet freigeben.
final class RetryDirect extends ItemAction {
  const RetryDirect(super.id, this.deviceId, this.pause);

  final String deviceId;
  final Duration pause;

  @override
  String toString() => 'RetryDirect($id, $deviceId, ${pause.inSeconds} s)';
}

/// Bestätigungen dieser Geräte laden und prüfen.
final class VerifyAcks extends ItemAction {
  const VerifyAcks(super.id, this.deviceIds);

  final List<String> deviceIds;

  @override
  String toString() => 'VerifyAcks($id, $deviceIds)';
}

/// Gesendetes Element abschließen: Verlauf schreiben, Outbox leeren, ggf. Server aufräumen.
final class FinishOutbox extends ItemAction {
  const FinishOutbox(super.id, this.outcome, {required this.deleteRemote});

  final HistoryOutcome outcome;
  final bool deleteRemote;

  @override
  String toString() => 'FinishOutbox($id, ${outcome.name}, deleteRemote: $deleteRemote)';
}

/// Eingang nur anbieten (Benachrichtigung „Herunterladen", PLAN D11).
final class OfferIncoming extends ItemAction {
  const OfferIncoming(super.id);

  @override
  String toString() => 'OfferIncoming($id)';
}

/// Chunks laden, entschlüsseln, Prüfsumme vergleichen (fortsetzbar).
final class DownloadItem extends ItemAction {
  const DownloadItem(super.id);

  @override
  String toString() => 'DownloadItem($id)';
}

/// Empfang bestätigen.  [remotePresent] = Element liegt noch auf dem Server;
/// sonst wird nur lokal abgeschlossen.
final class WriteAck extends ItemAction {
  const WriteAck(super.id, {required this.remotePresent});

  final bool remotePresent;

  @override
  String toString() => 'WriteAck($id, remotePresent: $remotePresent)';
}

/// Bestätigung für ein direkt empfangenes Element auf den Server legen.
/// WHY: die Antwort an den Sender kann verloren gegangen sein; er lädt dann auf WebDAV hoch.
final class ConfirmReceived extends ItemAction {
  const ConfirmReceived(super.id, this.receivedAt);

  final DateTime receivedAt;

  @override
  String toString() => 'ConfirmReceived($id)';
}

/// Unfertigen Eingang aufgeben, weil das Element vom Server verschwunden ist.
/// [outcome] für den Verlauf: `expired` (Frist vorbei) oder `cancelledByPeer` (Absender hat
/// abgebrochen: vor Fristende löscht nur er den Ordner, PROTOCOL §5 „Abbrechen").
final class DropIncoming extends ItemAction {
  const DropIncoming(super.id, this.outcome);

  final HistoryOutcome outcome;

  @override
  String toString() => 'DropIncoming($id, ${outcome.name})';
}

/// Einem Empfänger direkt melden, dass der Sender abbricht (PROTOCOL §6 „Abbrechen").
/// Ein Versuch je Lauf; scheitert er, verwirft der Empfänger seinen Teil später selbst.
final class NotifyCancel extends ItemAction {
  const NotifyCancel(super.id, this.deviceId, this.route);

  final String deviceId;
  final DirectRoute route;

  @override
  String toString() => 'NotifyCancel($id, $deviceId, $route)';
}

/// Absage (Bestätigung mit `declined`) auf den Server legen (PROTOCOL §5 „Abbrechen").
final class WriteDecline extends ItemAction {
  const WriteDecline(super.id);

  @override
  String toString() => 'WriteDecline($id)';
}

/// Abgesagten Eingang vergessen: Frist vorbei, kein Sender kann ihn mehr schicken.
final class ForgetDeclined extends ItemAction {
  const ForgetDeclined(super.id);

  @override
  String toString() => 'ForgetDeclined($id)';
}

/// Ganzen Element-Ordner auf dem Server löschen.
final class DeleteRemoteItem extends ItemAction {
  const DeleteRemoteItem(super.id);

  @override
  String toString() => 'DeleteRemoteItem($id)';
}

/// Nur die Daten löschen; Manifest und Bestätigungen bleiben für den Sender (PLAN D18).
final class DeleteRemoteChunks extends ItemAction {
  const DeleteRemoteChunks(super.id);

  @override
  String toString() => 'DeleteRemoteChunks($id)';
}
