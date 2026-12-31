// WHAT: Die Inbox: nimmt eingehende Elemente Stück für Stück an, prüft sie und schließt sie ab.
// WHY: ein Modul: WebDAV-Abruf (SyncEngine) und Direktempfang (Direkt-Server) schreiben dieselben Dateien – auch gleichzeitig.
// Jede Funktion hier ist je Element unteilbar und liest den Zustand neu von der Platte, statt einer älteren Kopie zu trauen.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/hash_worker.dart';
import 'package:simpleshare/core/sync/events.dart';
import 'package:simpleshare/core/sync/progress.dart';

const String _tag = 'inbox';

enum ChunkResult {
  /// Geprüft und gespeichert (oder schon vorhanden).
  stored,

  /// Lässt sich nicht entschlüsseln, hat die falsche Länge oder Nummer.
  bad,

  /// Für dieses Element werden gerade keine Chunks angenommen.
  notOpen,
}

enum FinishResult {
  /// Vollständig und geprüft (auch: war es schon).
  received,

  /// Prüfsumme passt nicht → verworfen, wird nie bestätigt.
  rejected,

  /// Es fehlen noch Chunks.
  incomplete,
}

Future<Uint8List> sha256OfFile(File file) async =>
    Uint8List.fromList((await hash.sha256.bind(file.openRead()).first).bytes);

/// SHA-256 eines Eingangs, Chunk für Chunk beim Schreiben gerechnet (im [HashWorker]).
/// Gilt nur, solange die Chunks lückenlos der Reihe nach kamen; nach Fortsetzen (Neustart,
/// Wegwechsel) oder anderer Reihenfolge rechnet [Inbox.finish] wie bisher über die Datei.
class _RunningHash {
  _RunningHash(this.worker);

  final HashWorker worker;

  /// Nummer des Chunks, der als nächster dazukommen muss.
  int next = 0;

  Future<void> add(Uint8List plain) async {
    await worker.add(plain);
    next++;
  }
}

class Inbox {
  Inbox({required this.identity, required this.store, required this.clock, required this.emit});

  final Identity identity;
  final LocalStore store;
  final Clock clock;
  final void Function(SyncEvent event) emit;
  final Map<String, Future<void>> _tails = <String, Future<void>>{};

  /// Laufende Prüfsummen (nur im Speicher; s. [_RunningHash]).
  final Map<String, _RunningHash> _hashes = <String, _RunningHash>{};

  /// Führt [body] aus, sobald kein anderer Schritt für dasselbe Element mehr läuft.
  Future<T> _locked<T>(String id, Future<T> Function() body) {
    final Future<T> result = (_tails[id] ?? Future<void>.value()).then((_) => body());
    final Future<void> tail = result.then<void>((_) {}, onError: (Object _) {});
    _tails[id] = tail;
    unawaited(
      tail.whenComplete(() {
        if (identical(_tails[id], tail)) {
          _tails.remove(id);
        }
      }),
    );
    return result;
  }

  InboxEntry _fresh(
    Manifest manifest,
    InboxStatus status, {
    DateTime? directAt,
    String? friendId,
  }) => InboxEntry(
    manifest: manifest,
    status: status,
    userRequested: false,
    doneChunks: const <int>{},
    receivedAt: null,
    directAt: directAt,
    transfer: null,
    friendId: friendId,
  );

  /// Eingang nur anbieten (PLAN D11).
  Future<void> offer(Manifest manifest) => _locked(manifest.itemId, () async {
    if (await store.inboxEntry(manifest.itemId) != null) {
      return;
    }
    final InboxEntry entry = _fresh(manifest, InboxStatus.offered);
    await store.saveInbox(entry);
    emit(ItemOffered(entry));
  });

  /// Nutzer hat bei einem angebotenen Element „Herunterladen" getippt.
  Future<void> requestDownload(String id) => _locked(id, () async {
    final InboxEntry entry = await store.inboxEntry(id) ?? (throw StateError('Kein Eingang $id'));
    await store.saveInbox(entry.copyWith(userRequested: true));
  });

  /// Beginnt oder setzt das Laden fort.  [direct] = die Daten kommen über den Direktweg.
  /// `null`, wenn unter dieser ID schon ein Eingang mit ANDEREM Manifest liegt.
  /// [friendId]: Freundschaft des Absenders (PLAN D45); `null` = eigene Gruppe.
  Future<InboxEntry?> open(Manifest manifest, {required bool direct, String? friendId}) =>
      _locked(manifest.itemId, () async {
        final DateTime? directAt = direct ? clock() : null;
        final InboxEntry? existing = await store.inboxEntry(manifest.itemId);
        if (existing == null) {
          final InboxEntry entry = _fresh(
            manifest,
            InboxStatus.downloading,
            directAt: directAt,
            friendId: friendId,
          );
          await store.saveInbox(entry);
          return entry;
        }
        final bool sameManifest = constantTimeEquals(
          canonicalJson(existing.manifest.toJson()),
          canonicalJson(manifest.toJson()),
        );
        if (!sameManifest || existing.friendId != friendId) {
          return null;
        }
        if (existing.status != InboxStatus.offered && existing.status != InboxStatus.downloading) {
          return existing;
        }
        final InboxEntry entry = existing.copyWith(
          status: InboxStatus.downloading,
          directAt: directAt,
        );
        await store.saveInbox(entry);
        return entry;
      });

  /// Prüft einen verschlüsselten Chunk (Länge, Echtheit) und schreibt ihn an seine Stelle.
  /// [time] misst Entschlüsseln, Schreiben und Speichern des Stands.
  Future<ChunkResult> addChunk(
    String id,
    int index,
    Uint8List sealed, {
    required bool direct,
    required StageTimer time,
  }) => _locked(id, () async {
    final InboxEntry? entry = await store.inboxEntry(id);
    if (entry == null || entry.status != InboxStatus.downloading) {
      return ChunkResult.notOpen;
    }
    final Manifest manifest = entry.manifest;
    if (index < 0 || index >= manifest.chunkCount) {
      return ChunkResult.bad;
    }
    if (entry.doneChunks.contains(index)) {
      return ChunkResult.stored;
    }
    final int length = manifest.plainChunkLength(index);
    if (sealed.length != length + config.aeadOverheadBytes) {
      return ChunkResult.bad;
    }
    final Uint8List plain;
    try {
      plain = await time(
        TransferStage.decrypt,
        () => openChunk(
          dek: manifest.dek,
          itemId: id,
          index: index,
          isLast: index == manifest.chunkCount - 1,
          sealed: sealed,
        ),
      );
    } on AeadException {
      return ChunkResult.bad;
    }
    await time(TransferStage.write, () async {
      // WHY append: öffnet zum Schreiben, ohne vorhandene Chunks abzuschneiden.
      final RandomAccessFile sink = await store.inboxDataFile(id).open(mode: FileMode.append);
      try {
        await sink.setPosition(index * manifest.chunkSize);
        await sink.writeFrom(plain);
        await sink.flush();
      } finally {
        await sink.close();
      }
    });
    await time(TransferStage.verify, () => _hashChunk(entry, index, plain));
    await time(
      TransferStage.save,
      () => store.saveInbox(
        entry.copyWith(
          doneChunks: <int>{...entry.doneChunks, index},
          directAt: direct ? clock() : null,
        ),
      ),
    );
    return ChunkResult.stored;
  });

  /// Chunk in die laufende Prüfsumme; passt er nicht in die Reihe, gilt sie nicht mehr.
  /// WHY nur einreihen: gerechnet wird im Nebenrechner, der Chunk ist sofort bestätigt.
  Future<void> _hashChunk(InboxEntry entry, int index, Uint8List plain) async {
    final String id = entry.itemId;
    final _RunningHash? running = _hashes[id];
    if (running != null && running.next == index) {
      await running.add(plain);
    } else if (running == null && index == 0 && entry.doneChunks.isEmpty) {
      final _RunningHash started = _hashes[id] = _RunningHash(await HashWorker.start());
      await started.add(plain);
    } else {
      _dropHash(id);
    }
  }

  void _dropHash(String id) => _hashes.remove(id)?.worker.kill();

  /// SHA-256 der empfangenen Datei: aus der laufenden Prüfsumme, sonst über die Datei.
  Future<Uint8List> _sha256(InboxEntry entry, File data) async {
    final _RunningHash? running = _hashes.remove(entry.itemId);
    if (running != null && running.next == entry.manifest.chunkCount) {
      return running.worker.close();
    }
    running?.worker.kill();
    return sha256OfFile(data);
  }

  /// Alle Chunks da → Größe und SHA-256 über alles prüfen (PROTOCOL §5).
  /// [ticket] = laufender Empfang; endet hier nach der Prüfung, sein Ergebnis kommt in den
  /// Verlauf.  `null` = keine Anzeige lief (alle Chunks waren schon da) → Dauer unbekannt.
  /// Endet der Empfang hier nicht, bricht der Aufrufer das Ticket ab.
  Future<FinishResult> finish(String id, {required TransferTicket? ticket}) =>
      _locked(id, () async {
        final InboxEntry? entry = await store.inboxEntry(id);
        if (entry == null) {
          // Schon gespeichert und entfernt?  Dann gilt die „gesehen"-Liste.
          return (await store.seen())[id] == null ? FinishResult.incomplete : FinishResult.received;
        }
        if (entry.status == InboxStatus.received || entry.status == InboxStatus.acked) {
          return FinishResult.received;
        }
        if (entry.status != InboxStatus.downloading || !entry.complete) {
          return FinishResult.incomplete;
        }
        final Manifest manifest = entry.manifest;
        final File data = store.inboxDataFile(id);
        final StageTimer time = ticket?.time ?? untimed;
        final bool intact = await time(
          TransferStage.verify,
          () async =>
              await data.length() == manifest.size &&
              constantTimeEquals(await _sha256(entry, data), manifest.sha256),
        );
        if (!intact) {
          await _reject(entry, 'Prüfsumme passt nicht');
          return FinishResult.rejected;
        }
        final TransferRecord? transfer = ticket?.end();
        final DateTime now = clock();
        // „gesehen" zuerst: ein empfangenes Element wird nie neu geladen.
        await store.markSeen(id, now, receivedAt: now);
        await store.saveInbox(
          entry.copyWith(status: InboxStatus.received, receivedAt: now, transfer: transfer),
        );
        return FinishResult.received;
      });

  /// Verwirft einen halb geladenen Eingang für immer (PROTOCOL §5: nie bestätigen, nie neu laden).
  Future<void> reject(String id, String reason) => _locked(id, () async {
    final InboxEntry? entry = await store.inboxEntry(id);
    if (entry != null && entry.status == InboxStatus.downloading) {
      await _reject(entry, reason);
    }
  });

  Future<void> _reject(InboxEntry entry, String reason) async {
    final DateTime now = clock();
    Log.d(_tag, 'Eingang ${entry.itemId} verworfen: $reason');
    await store.markSeen(entry.itemId, now, receivedAt: null);
    await store.removeInbox(entry.itemId);
    _dropHash(entry.itemId);
    await store.addHistory(
      HistoryEntry.of(
        entry.manifest,
        direction: HistoryDirection.received,
        outcome: HistoryOutcome.failed,
        at: now,
        transfers: const <String, TransferRecord>{},
        failure: FailureReason.damaged,
        wayFailures: const <WayFailure>[],
        friendId: entry.friendId,
      ),
    );
    emit(IncomingRejected(entry.manifest, reason));
  }

  /// Empfangszeit eines vollständig empfangenen Elements; `null`, wenn es das (noch) nicht ist.
  Future<DateTime?> receivedAt(String id) async =>
      (await store.inboxEntry(id))?.receivedAt ?? (await store.seen())[id];

  /// `ack-<deviceId>.bin` dieses Geräts (PROTOCOL §4).
  /// [keys] = die des Absenders: Gruppe (WebDAV) bzw. die der Direkt-Session (Freund, E5).
  Future<Uint8List> sealAck(String itemId, DateTime receivedAt, GroupKeys keys) =>
      _sealAck(itemId, receivedAt, keys, declined: false);

  Future<Uint8List> _sealAck(
    String itemId,
    DateTime at,
    GroupKeys keys, {
    required bool declined,
  }) => sealSigned(
    key: keys.meta,
    aad: Aad.ack(itemId, identity.deviceId),
    body: Ack(
      itemId: itemId,
      deviceId: identity.deviceId,
      receivedAt: at,
      declined: declined,
    ).toJson(),
    signer: identity.keyPair,
  );

  /// Bestätigung ist raus → Eingang abschließen und der Plattform melden (PLAN D11/D12).
  Future<void> markAcked(String id) => _locked(id, () async {
    final InboxEntry? entry = await store.inboxEntry(id);
    if (entry == null || entry.status != InboxStatus.received) {
      return;
    }
    final InboxEntry acked = entry.copyWith(status: InboxStatus.acked);
    await store.saveInbox(acked);
    await store.addHistory(
      HistoryEntry.of(
        entry.manifest,
        direction: HistoryDirection.received,
        outcome: HistoryOutcome.received,
        at: clock(),
        transfers: <String, TransferRecord>{
          if (entry.transfer case final TransferRecord t) entry.manifest.sender: t,
        },
        failure: null,
        wayFailures: const <WayFailure>[],
        friendId: entry.friendId,
      ),
    );
    emit(ItemReceived(acked, store.inboxDataFile(id)));
  });

  /// Unfertigen Eingang aufgeben: Element ist abgelaufen, verschwunden oder vom Absender
  /// abgebrochen.  [outcome] steht so im Verlauf.
  Future<void> drop(String id, HistoryOutcome outcome) => _locked(id, () async {
    final InboxEntry? entry = await store.inboxEntry(id);
    if (entry == null || !_unfinished(entry)) {
      return;
    }
    final DateTime now = clock();
    // WHY „gesehen" nur bei Abbruch: dann wird es nie wieder geladen, auch nicht über einen
    // anderen Weg.  Ein bloß liegengebliebener Direkt-Rest darf später erneut kommen.
    if (outcome == HistoryOutcome.cancelledByPeer) {
      await store.markSeen(id, now, receivedAt: null);
    }
    await store.removeInbox(id);
    _dropHash(id);
    await _history(entry, outcome, now);
    emit(IncomingDropped(entry));
  });

  /// Nutzer hat bei einem unfertigen Eingang „X" getippt: Daten löschen, Absage merken
  /// (PROTOCOL §5 „Abbrechen").  `false` = nichts mehr abzubrechen (schon fertig oder weg).
  Future<bool> decline(String id) => _locked(id, () async {
    final InboxEntry? entry = await store.inboxEntry(id);
    if (entry == null || !_unfinished(entry)) {
      return false;
    }
    final DateTime now = clock();
    await store.markSeen(id, now, receivedAt: null);
    // Erst den Zustand, dann die Daten: ein Chunk, der jetzt noch kommt, findet `declined`.
    await store.saveInbox(entry.copyWith(status: InboxStatus.declined, doneChunks: const <int>{}));
    _dropHash(id);
    final File data = store.inboxDataFile(id);
    if (await data.exists()) {
      await data.delete();
    }
    await _history(entry, HistoryOutcome.cancelled, now);
    emit(IncomingDropped(entry));
    return true;
  });

  /// Absage-Datei (Bestätigung mit `declined`) für [itemId].
  Future<Uint8List> sealDecline(String itemId, GroupKeys keys) =>
      _sealAck(itemId, clock(), keys, declined: true);

  /// Abgesagten Eingang vergessen (Frist vorbei).
  Future<void> forget(String id) => _locked(id, () async {
    if ((await store.inboxEntry(id))?.status == InboxStatus.declined) {
      await store.removeInbox(id);
    }
  });

  static bool _unfinished(InboxEntry entry) =>
      entry.status == InboxStatus.offered || entry.status == InboxStatus.downloading;

  Future<void> _history(InboxEntry entry, HistoryOutcome outcome, DateTime at) => store.addHistory(
    HistoryEntry.of(
      entry.manifest,
      direction: HistoryDirection.received,
      outcome: outcome,
      at: at,
      transfers: const <String, TransferRecord>{},
      failure: null,
      wayFailures: const <WayFailure>[],
      friendId: entry.friendId,
    ),
  );

  /// Die Plattform hat ein empfangenes Element gespeichert oder kopiert → lokale Kopie löschen.
  Future<void> consume(String id) => _locked(id, () async {
    if ((await store.inboxEntry(id))?.status != InboxStatus.acked) {
      throw StateError('Eingang $id ist nicht abgeschlossen');
    }
    await store.removeInbox(id);
  });
}
