// WHAT: Lokaler Zustand als Modelle: Outbox, Inbox, Vertrauen, Verlauf (PROTOCOL §8).
// WHY: getrennt vom Protokoll: diese Formate verlassen das Gerät nie und dürfen sich ändern.

import 'dart:typed_data';

import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/sync/progress.dart';

// --- Outbox ---

/// Wohin ein Element gehen soll.  `null` in [OutboxMeta.target] = noch nicht gewählt.
sealed class SendTarget {
  const SendTarget();

  factory SendTarget.fromJson(Map<String, Object?> json) => switch (json) {
    {'all': true} => const SendToAll(),
    {'devices': List<Object?> _} => SendToDevices(readIdList(json, 'devices')),
    {'friend': String _} => SendToFriend(readId(json, 'friend')),
    _ => throw const FormatException('target: unbekanntes Format'),
  };

  Map<String, Object?> toJson();
}

/// An alle Geräte, die beim Senden vertraut sind (PLAN D6: Text/Zwischenablage).
final class SendToAll extends SendTarget {
  const SendToAll();

  @override
  Map<String, Object?> toJson() => <String, Object?>{'all': true};
}

final class SendToDevices extends SendTarget {
  const SendToDevices(this.deviceIds);

  final List<String> deviceIds;

  @override
  Map<String, Object?> toJson() => <String, Object?>{'devices': deviceIds};
}

/// An genau einen Freund, nur direkt im WLAN (PLAN D45, Plan F_freunde E7–E9).
/// WHY eigene Art statt [SendToDevices]: das Ziel bleibt ein Freund, auch wenn er inzwischen
/// entfernt wurde – so geht das Element nie über WebDAV.
final class SendToFriend extends SendTarget {
  SendToFriend(this.friendId) {
    checkId(friendId, 'friend');
  }

  final String friendId;

  @override
  Map<String, Object?> toJson() => <String, Object?>{'friend': friendId};
}

/// `meta.json`: schreibt die Quelle (Teilen-Ziel, Drop, Kachel …), nie die SyncEngine.
class OutboxMeta {
  OutboxMeta({
    required this.id,
    required this.kind,
    required this.clipboard,
    required this.name,
    required this.mime,
    required this.batchId,
    required this.createdAt,
    required this.target,
    required this.largeApproved,
    required this.cancelled,
  }) {
    checkId(id, 'id');
  }

  factory OutboxMeta.fromJson(Map<String, Object?> json) => OutboxMeta(
    id: readId(json, 'id'),
    kind: readEnum(json, 'kind', ItemKind.values),
    clipboard: readField<bool>(json, 'clipboard'),
    name: readField<String>(json, 'name'),
    mime: readField<String>(json, 'mime'),
    batchId: readOptional<String>(json, 'batchId'),
    createdAt: readTime(json, 'createdAt'),
    target: switch (readOptional<Map<String, Object?>>(json, 'target')) {
      null => null,
      final Map<String, Object?> t => SendTarget.fromJson(t),
    },
    // WHY optional: Einträge aus Versionen davor kennen das Feld nicht → nicht freigegeben.
    largeApproved: readOptional<bool>(json, 'largeApproved') ?? false,
    // WHY optional: wie oben; ältere Einträge sind nie abgebrochen.
    cancelled: readOptional<bool>(json, 'cancelled') ?? false,
  );

  final String id;
  final ItemKind kind;
  final bool clipboard;
  final String name;
  final String mime;
  final String? batchId;
  final DateTime createdAt;
  final SendTarget? target;

  /// Nutzer hat „trotzdem senden" gewählt: die Größengrenze ohne WLAN gilt für dieses Element
  /// nicht mehr (PLAN D9).
  final bool largeApproved;

  /// Nutzer hat auf „X" getippt: nicht mehr senden, Kopie auf dem Server löschen.
  final bool cancelled;

  OutboxMeta withTarget(SendTarget newTarget) => _copy(target: newTarget);

  OutboxMeta withLargeApproved() => _copy(largeApproved: true);

  OutboxMeta withCancelled() => _copy(cancelled: true);

  OutboxMeta _copy({SendTarget? target, bool? largeApproved, bool? cancelled}) => OutboxMeta(
    id: id,
    kind: kind,
    clipboard: clipboard,
    name: name,
    mime: mime,
    batchId: batchId,
    createdAt: createdAt,
    target: target ?? this.target,
    largeApproved: largeApproved ?? this.largeApproved,
    cancelled: cancelled ?? this.cancelled,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'kind': kind.name,
    'clipboard': clipboard,
    'name': name,
    'mime': mime,
    'batchId': batchId,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'target': target?.toJson(),
    'largeApproved': largeApproved,
    'cancelled': cancelled,
  };
}

/// `state.json`: schreibt nur die SyncEngine.  Entsteht beim Vorbereiten;
/// ab dann stehen Empfänger, Schlüssel und Prüfsumme fest (PLAN D7).
class OutboxState {
  OutboxState({
    required this.manifest,
    required this.committed,
    required this.delivered,
    required this.declined,
    required this.transfers,
    required this.prepareTime,
    required this.wayFailures,
  });

  factory OutboxState.fromJson(Map<String, Object?> json) => OutboxState(
    manifest: Manifest.fromJson(readField<Map<String, Object?>>(json, 'manifest')),
    committed: readField<bool>(json, 'committed'),
    delivered: <String, DateTime>{
      for (final MapEntry<String, Object?> e in readField<Map<String, Object?>>(
        json,
        'delivered',
      ).entries)
        checkId(e.key, 'delivered'): DateTime.fromMillisecondsSinceEpoch(
          e.value is int ? e.value! as int : throw const FormatException('delivered: keine Zeit'),
          isUtc: true,
        ),
    },
    // WHY optional: Stände älterer Versionen kennen keine Absagen.
    declined: switch (json['declined']) {
      null => const <String>{},
      _ => readIdList(json, 'declined').toSet(),
    },
    transfers: readTransfers(json),
    prepareTime: switch (readOptional<int>(json, 'prepareMs')) {
      null => null,
      final int ms => Duration(milliseconds: ms),
    },
    wayFailures: readWayFailures(json),
  );

  final Manifest manifest;

  /// Manifest liegt auf dem Server (Existenz = Commit, PROTOCOL §1).
  final bool committed;

  /// Empfänger → Zeitpunkt aus dessen geprüfter Empfangsbestätigung.
  final Map<String, DateTime> delivered;

  /// Empfänger, die mit geprüfter Absage abgebrochen haben (PROTOCOL §5 „Abbrechen").
  final Set<String> declined;

  /// Empfänger → Weg und Dauer der Übertragung zu ihm (WebDAV: das Hochladen).
  final Map<String, TransferRecord> transfers;

  /// Dauer des Vorbereitens (Prüfsumme).  `null` = unbekannt (Datei vor der Zeitmessung).
  final Duration? prepareTime;

  /// Direktwege, die für dieses Element nicht geklappt haben (neueste zuletzt, begrenzt).
  final List<WayFailure> wayFailures;

  /// Empfänger ist fertig: hat bestätigt oder abgesagt.  Ihn bedient niemand mehr.
  bool isDone(String recipient) => delivered.containsKey(recipient) || declined.contains(recipient);

  bool get allDone => manifest.recipients.every(isDone);

  OutboxState copyWith({
    bool? committed,
    Map<String, DateTime>? delivered,
    Set<String>? declined,
    Map<String, TransferRecord>? transfers,
    List<WayFailure>? wayFailures,
  }) => OutboxState(
    manifest: manifest,
    committed: committed ?? this.committed,
    delivered: delivered ?? this.delivered,
    declined: declined ?? this.declined,
    transfers: transfers ?? this.transfers,
    prepareTime: prepareTime,
    wayFailures: wayFailures ?? this.wayFailures,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'manifest': manifest.toJson(),
    'committed': committed,
    'delivered': <String, Object?>{
      for (final MapEntry<String, DateTime> e in delivered.entries)
        e.key: e.value.millisecondsSinceEpoch,
    },
    'declined': declined.toList()..sort(),
    'transfers': transfersToJson(transfers),
    if (prepareTime case final Duration d) 'prepareMs': d.inMilliseconds,
    'wayFailures': wayFailuresToJson(wayFailures),
  };

  /// Schon gemessene Schritte für den Beginn einer Übertragung.
  Map<TransferStage, Duration> get stagesBefore => <TransferStage, Duration>{
    if (prepareTime case final Duration d) TransferStage.prepare: d,
  };
}

class OutboxEntry {
  const OutboxEntry({required this.meta, required this.state});

  final OutboxMeta meta;

  /// `null` = noch nicht vorbereitet.
  final OutboxState? state;
}

// --- Inbox ---

enum InboxStatus {
  /// Wartet auf „Herunterladen" (PLAN D11) oder auf den Vordergrund.
  offered,

  /// Chunks werden geladen (auch nach Abbruch).
  downloading,

  /// Vollständig und geprüft; Empfangsbestätigung steht noch aus.
  received,

  /// Bestätigt.  Wartet darauf, dass die Plattform speichert oder kopiert.
  acked,

  /// Nutzer hat abgebrochen; die Daten sind gelöscht.  Der Eintrag bleibt bis zum Ende der
  /// Frist, damit dieses Gerät dem Sender auf jedem Weg absagen kann (PROTOCOL §5 „Abbrechen").
  declined,
}

class InboxEntry {
  InboxEntry({
    required this.manifest,
    required this.status,
    required this.userRequested,
    required this.doneChunks,
    required this.receivedAt,
    required this.directAt,
    required this.transfer,
    required this.friendId,
  });

  factory InboxEntry.fromJson(Map<String, Object?> json) => InboxEntry(
    manifest: Manifest.fromJson(readField<Map<String, Object?>>(json, 'manifest')),
    status: readEnum(json, 'status', InboxStatus.values),
    userRequested: readField<bool>(json, 'userRequested'),
    doneChunks: readField<List<Object?>>(json, 'doneChunks')
        .map((Object? e) => e is int ? e : throw const FormatException('doneChunks: keine Zahl'))
        .toSet(),
    receivedAt: json['receivedAt'] == null ? null : readTime(json, 'receivedAt'),
    directAt: json['directAt'] == null ? null : readTime(json, 'directAt'),
    transfer: switch (readOptional<Map<String, Object?>>(json, 'transfer')) {
      null => null,
      final Map<String, Object?> t => TransferRecord.fromJson(t),
    },
    friendId: switch (readOptional<String>(json, 'friendId')) {
      null => null,
      final String id => checkId(id, 'friendId'),
    },
  );

  final Manifest manifest;
  final InboxStatus status;

  /// Nutzer hat „Herunterladen" getippt.
  final bool userRequested;
  final Set<int> doneChunks;
  final DateTime? receivedAt;

  /// Letzter Empfang über den Direktweg; `null` = nie.
  /// WHY: ein direkt begonnenes Element liegt (noch) nicht auf dem Server und darf deshalb
  /// nicht als „vom Server verschwunden" aufgegeben werden.
  final DateTime? directAt;

  /// Weg und Dauer des Empfangs; `null` = unbekannt (z. B. alle Chunks lagen schon da).
  final TransferRecord? transfer;

  /// Freundschaft, von der das Element kam (beim Annehmen festgehalten); `null` = eigene Gruppe.
  /// WHY fest: die Geräteliste des Freundes kann sich danach ändern (Gegenprüfung 2026-12-26).
  final String? friendId;

  String get itemId => manifest.itemId;

  bool get complete => doneChunks.length == manifest.chunkCount;

  InboxEntry copyWith({
    InboxStatus? status,
    bool? userRequested,
    Set<int>? doneChunks,
    DateTime? receivedAt,
    DateTime? directAt,
    TransferRecord? transfer,
  }) => InboxEntry(
    manifest: manifest,
    status: status ?? this.status,
    userRequested: userRequested ?? this.userRequested,
    doneChunks: doneChunks ?? this.doneChunks,
    receivedAt: receivedAt ?? this.receivedAt,
    directAt: directAt ?? this.directAt,
    transfer: transfer ?? this.transfer,
    friendId: friendId,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'manifest': manifest.toJson(),
    'status': status.name,
    'userRequested': userRequested,
    'doneChunks': doneChunks.toList()..sort(),
    'receivedAt': receivedAt?.millisecondsSinceEpoch,
    'directAt': directAt?.millisecondsSinceEpoch,
    'transfer': transfer?.toJson(),
    'friendId': friendId,
  };
}

// --- Vertrauen ---

/// Ein Gerät, dessen Schlüssel dieses Gerät fest zugeordnet hat.
class TrustedDevice {
  TrustedDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.publicKey,
  }) {
    checkId(id, 'id');
  }

  factory TrustedDevice.fromRecord(DeviceRecord record) => TrustedDevice(
    id: record.id,
    name: record.name,
    platform: record.platform,
    publicKey: record.publicKey,
  );

  factory TrustedDevice.fromJson(Map<String, Object?> json) => TrustedDevice(
    id: readId(json, 'id'),
    name: readField<String>(json, 'name'),
    platform: readEnum(json, 'platform', DevicePlatform.values),
    publicKey: readBytes(json, 'publicKey', 32),
  );

  final String id;
  final String name;
  final DevicePlatform platform;
  final Uint8List publicKey;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'platform': platform.name,
    'publicKey': b64Encode(publicKey),
  };
}

/// `trusted_devices.json`.  Enthält immer auch das eigene Gerät.
class TrustState {
  TrustState({required this.devices, required this.blocked, required this.announced});

  factory TrustState.fromJson(Map<String, Object?> json) => TrustState(
    devices: <String, TrustedDevice>{
      for (final TrustedDevice d in readField<List<Object?>>(json, 'devices').map(
        (Object? e) => e is Map<String, Object?>
            ? TrustedDevice.fromJson(e)
            : throw const FormatException('devices: kein Objekt'),
      ))
        d.id: d,
    },
    blocked: readIdList(json, 'blocked').toSet(),
    announced: readIdList(json, 'announced').toSet(),
  );

  final Map<String, TrustedDevice> devices;

  /// Abgelehnt: nie erneut fragen (PROTOCOL §5).
  final Set<String> blocked;

  /// Für diese wartenden Geräte wurde schon „zulassen?" gemeldet.
  final Set<String> announced;

  Map<String, Object?> toJson() => <String, Object?>{
    'devices': devices.values.map((TrustedDevice d) => d.toJson()).toList(),
    'blocked': blocked.toList()..sort(),
    'announced': announced.toList()..sort(),
  };
}

// --- Verlauf ---

enum HistoryDirection { sent, received }

enum HistoryOutcome {
  /// Empfangen und geprüft (Empfängerseite).
  received,

  /// Alle Empfänger haben bestätigt.
  delivered,

  /// Frist abgelaufen, bevor alle bestätigt haben.
  expired,

  /// Vom Server verschwunden, bevor dieses Gerät alle Bestätigungen gesehen hat.
  removed,

  /// Konnte nicht gesendet oder nicht geprüft werden.
  failed,

  /// Dieses Gerät hat abgebrochen (X).
  cancelled,

  /// Die Gegenseite hat abgebrochen: Absender (empfangen) bzw. alle Empfänger (gesendet).
  cancelledByPeer,
}

/// Warum ein Element fehlschlug (Anzeige im Verlauf).
enum FailureReason {
  /// Über der Höchstgröße (PLAN D8).
  tooLarge,

  /// Empfänger unbekannt, Name ungültig o. Ä. – lässt sich nie senden.
  notSendable,

  /// Quelldatei fehlt oder passt nicht mehr zur Prüfsumme.
  sourceMissing,

  /// Empfang: Daten passten nicht zum Manifest.
  damaged,
}

class HistoryEntry {
  HistoryEntry({
    required this.itemId,
    required this.direction,
    required this.outcome,
    required this.kind,
    required this.clipboard,
    required this.name,
    required this.size,
    required this.peers,
    required this.at,
    required this.transfers,
    required this.failure,
    required this.wayFailures,
    required this.friendId,
  });

  factory HistoryEntry.fromJson(Map<String, Object?> json) => HistoryEntry(
    itemId: readId(json, 'itemId'),
    direction: readEnum(json, 'direction', HistoryDirection.values),
    outcome: readEnum(json, 'outcome', HistoryOutcome.values),
    kind: readEnum(json, 'kind', ItemKind.values),
    clipboard: readField<bool>(json, 'clipboard'),
    name: readOptional<String>(json, 'name'),
    size: readField<int>(json, 'size'),
    peers: readIdList(json, 'peers'),
    at: readTime(json, 'at'),
    transfers: readTransfers(json),
    failure: json['failure'] == null ? null : readEnum(json, 'failure', FailureReason.values),
    wayFailures: readWayFailures(json),
    friendId: switch (readOptional<String>(json, 'friendId')) {
      null => null,
      final String id => checkId(id, 'friendId'),
    },
  );

  /// Baut einen Eintrag aus einem Manifest.
  /// Zwischenablage: ohne Namen, weil der Verlauf dort keinen Inhalt zeigen darf (PLAN D29).
  factory HistoryEntry.of(
    Manifest manifest, {
    required HistoryDirection direction,
    required HistoryOutcome outcome,
    required DateTime at,
    required Map<String, TransferRecord> transfers,
    required FailureReason? failure,
    required List<WayFailure> wayFailures,
    required String? friendId,
  }) => HistoryEntry(
    itemId: manifest.itemId,
    direction: direction,
    outcome: outcome,
    kind: manifest.kind,
    clipboard: manifest.clipboard,
    name: manifest.clipboard ? null : manifest.name,
    size: manifest.size,
    peers: direction == HistoryDirection.sent ? manifest.recipients : <String>[manifest.sender],
    at: at,
    transfers: transfers,
    failure: failure,
    wayFailures: wayFailures,
    friendId: friendId,
  );

  final String itemId;
  final HistoryDirection direction;
  final HistoryOutcome outcome;
  final ItemKind kind;
  final bool clipboard;
  final String? name;
  final int size;

  /// Gesendet: Empfänger.  Empfangen: Absender.
  final List<String> peers;
  final DateTime at;

  /// Gegenstelle → Weg und Dauer.  Leer bei älteren Einträgen und wenn nichts übertragen wurde.
  final Map<String, TransferRecord> transfers;

  /// Nur bei `failed`; `null` bei älteren Einträgen.
  final FailureReason? failure;

  /// Gesendet: Direktwege, die nicht geklappt haben (Fehlersuche).  Empfangen: immer leer.
  final List<WayFailure> wayFailures;

  /// Empfangen von einem Freund: seine Freundschaft (wie `InboxEntry.friendId`); sonst `null`.
  /// WHY: der Name des Absenders kommt aus der Freundschaft, nicht aus der Geräte-ID (Fund 5).
  final String? friendId;

  Map<String, Object?> toJson() => <String, Object?>{
    'itemId': itemId,
    'direction': direction.name,
    'outcome': outcome.name,
    'kind': kind.name,
    'clipboard': clipboard,
    'name': name,
    'size': size,
    'peers': peers,
    'at': at.millisecondsSinceEpoch,
    'transfers': transfersToJson(transfers),
    'failure': failure?.name,
    'wayFailures': wayFailuresToJson(wayFailures),
    'friendId': friendId,
  };
}
