// WHAT: Lokaler Zustand auf der Platte: Outbox, Inbox, „gesehen", Vertrauen, Verlauf (PROTOCOL §8).
// WHY: ein Modul: nur hier stehen Dateinamen und Ordner; alle anderen arbeiten mit Modellen.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/store/json_file.dart';
import 'package:simpleshare/core/store/models.dart';

const String _tag = 'store';

class LocalStore {
  LocalStore(this.root);

  /// App-Datenordner dieses Geräts bzw. Profils.
  final Directory root;

  File _file(String a, [String? b, String? c]) => File(p.joinAll(<String>[root.path, a, ?b, ?c]));

  static String _id(String id) => checkId(id, 'id');

  Future<void> _tail = Future<void>.value();

  /// Lesen-ändern-schreiben an gemeinsamen Dateien (`seen.json`, `history.json`) nacheinander.
  /// WHY: Sync-Lauf und Direkt-Server arbeiten gleichzeitig; ohne Reihenfolge ginge ein
  /// Eintrag verloren.
  Future<T> _exclusive<T>(Future<T> Function() body) {
    final Future<T> result = _tail.then((_) => body());
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<List<String>> _itemDirs(String parent) async {
    final Directory dir = Directory(p.join(root.path, parent));
    if (!await dir.exists()) {
      return <String>[];
    }
    return dir
        .list()
        .where((FileSystemEntity e) => e is Directory)
        .map((FileSystemEntity e) => p.basename(e.path))
        .where(isValidId)
        .toList();
  }

  Future<void> _removeDir(String parent, String id) async {
    final Directory dir = Directory(p.join(root.path, parent, _id(id)));
    if (await dir.exists()) {
      await deleteWhileLocked(dir);
    }
  }

  // --- Outbox: outbox/<id>/{payload, meta.json, state.json} ---

  File outboxPayload(String id) => _file('outbox', _id(id), 'payload');

  /// Legt ein Element ab.  Erst die Daten, dann `meta.json`.
  /// WHY diese Reihenfolge: erst `meta.json` macht das Element sichtbar → nie halbe Daten.
  /// Scheitert es, wird der Ordner entfernt (WHY: ohne `meta.json` räumt ihn sonst niemand weg).
  Future<void> addOutbox(OutboxMeta meta, Stream<List<int>> payload) =>
      _addOutbox(meta, (File file) async {
        final IOSink sink = file.openWrite();
        try {
          await sink.addStream(payload);
          await sink.flush();
        } finally {
          await sink.close();
        }
      });

  /// Wie [addOutbox], übernimmt aber [source] per Umbenennen (gleiches Dateisystem, keine Kopie).
  /// WHY: ein ZIP (PLAN D43) bis 4 GiB bräuchte als Kopie ein drittes Mal Platz.
  Future<void> moveIntoOutbox(OutboxMeta meta, File source) =>
      _addOutbox(meta, (File file) => source.rename(file.path));

  Future<void> _addOutbox(OutboxMeta meta, Future<void> Function(File file) write) async {
    final File file = outboxPayload(meta.id);
    await file.parent.create(recursive: true);
    try {
      await write(file);
      await saveOutboxMeta(meta);
    } on Object {
      await removeOutbox(meta.id);
      rethrow;
    }
  }

  Future<void> saveOutboxMeta(OutboxMeta meta) =>
      writeJsonAtomic(_file('outbox', meta.id, 'meta.json'), meta.toJson());

  Future<void> saveOutboxState(String id, OutboxState state) =>
      writeJsonAtomic(_file('outbox', _id(id), 'state.json'), state.toJson());

  Future<OutboxEntry?> outboxEntry(String id) async {
    final Map<String, Object?>? meta;
    try {
      meta = await readJsonFile(_file('outbox', _id(id), 'meta.json'));
      if (meta == null) {
        return null;
      }
      final Map<String, Object?>? state = await readJsonFile(_file('outbox', id, 'state.json'));
      return OutboxEntry(
        meta: OutboxMeta.fromJson(meta),
        state: state == null ? null : OutboxState.fromJson(state),
      );
    } on FormatException catch (e) {
      // WHY überspringen statt abbrechen: `meta.json` schreiben auch native Quellen;
      // ein kaputter Eintrag darf nicht alle anderen blockieren.
      Log.d(_tag, 'Outbox-Eintrag $id unlesbar: ${e.message}');
      return null;
    }
  }

  /// Alle sichtbaren Elemente, älteste zuerst.
  Future<List<OutboxEntry>> outbox() async {
    final List<OutboxEntry> entries = <OutboxEntry>[
      for (final String id in await _itemDirs('outbox')) ?await outboxEntry(id),
    ];
    return entries
      ..sort((OutboxEntry a, OutboxEntry b) => a.meta.createdAt.compareTo(b.meta.createdAt));
  }

  Future<void> deleteOutboxPayload(String id) async {
    final File file = outboxPayload(id);
    if (await file.exists()) {
      await deleteWhileLocked(file);
    }
  }

  /// Bestätigung, die ein Empfänger auf dem Direktweg geliefert hat (PROTOCOL §6).
  /// WHY aufheben: geht das Element für andere Empfänger noch auf WebDAV, legt der Sender
  /// sie dort ab, damit die Aufräum-Regeln greifen.
  File _outboxAck(String id, String deviceId) =>
      _file('outbox', _id(id), 'ack-${_id(deviceId)}.bin');

  Future<void> saveOutboxAck(String id, String deviceId, List<int> sealed) =>
      writeBytesAtomic(_outboxAck(id, deviceId), sealed);

  Future<Uint8List?> outboxAck(String id, String deviceId) async {
    final File file = _outboxAck(id, deviceId);
    return await file.exists() ? file.readAsBytes() : null;
  }

  Future<void> removeOutbox(String id) => _removeDir('outbox', id);

  // --- Inbox: inbox/<id>/{state.json, data} ---

  /// Empfangene Daten.  Vollständig und geprüft erst ab Status `received` (state.json).
  /// WHY ein Dateiname ohne Umbenennen: der Status steht an genau einer Stelle.
  File inboxDataFile(String id) => _file('inbox', _id(id), 'data');

  Future<void> saveInbox(InboxEntry entry) =>
      writeJsonAtomic(_file('inbox', entry.itemId, 'state.json'), entry.toJson());

  Future<InboxEntry?> inboxEntry(String id) async {
    final Map<String, Object?>? json = await readJsonFile(_file('inbox', _id(id), 'state.json'));
    return json == null ? null : InboxEntry.fromJson(json);
  }

  Future<List<InboxEntry>> inbox() async => <InboxEntry>[
    for (final String id in await _itemDirs('inbox')) ?await inboxEntry(id),
  ];

  Future<void> removeInbox(String id) => _removeDir('inbox', id);

  // --- „gesehen"-Liste (Replay-Schutz, PROTOCOL §5) ---

  File get _seenFile => _file('seen.json');

  /// Element → {gesehen am, vollständig empfangen am (`null` = verworfen)}.
  Future<Map<String, ({int at, int? receivedAt})>> _readSeen() async {
    final Map<String, Object?> json = await readJsonFile(_seenFile) ?? <String, Object?>{};
    return <String, ({int at, int? receivedAt})>{
      for (final MapEntry<String, Object?> e in json.entries)
        checkId(e.key, 'seen'): switch (e.value) {
          {'at': final int at, 'receivedAt': final int? receivedAt} => (
            at: at,
            receivedAt: receivedAt,
          ),
          _ => throw const FormatException('seen: unbekanntes Format'),
        },
    };
  }

  /// Gesehene Elemente → Empfangszeit.  `null` = verworfen (wird nie bestätigt).
  Future<Map<String, DateTime?>> seen() async => <String, DateTime?>{
    for (final MapEntry<String, ({int at, int? receivedAt})> e in (await _readSeen()).entries)
      e.key: switch (e.value.receivedAt) {
        null => null,
        final int ms => DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
      },
  };

  /// Merkt ein Element und entfernt Einträge, die älter als die Aufbewahrungsfrist sind.
  /// [receivedAt] `null` = Element wurde verworfen.
  Future<void> markSeen(String itemId, DateTime now, {required DateTime? receivedAt}) =>
      _exclusive(() async {
        final int cutoff = now.subtract(config.seenRetention).millisecondsSinceEpoch;
        final Map<String, ({int at, int? receivedAt})> seen = await _readSeen()
          ..removeWhere((String _, ({int at, int? receivedAt}) e) => e.at < cutoff);
        seen[_id(itemId)] = (
          at: now.millisecondsSinceEpoch,
          receivedAt: receivedAt?.millisecondsSinceEpoch,
        );
        await writeJsonAtomic(_seenFile, <String, Object?>{
          for (final MapEntry<String, ({int at, int? receivedAt})> e in seen.entries)
            e.key: <String, Object?>{'at': e.value.at, 'receivedAt': e.value.receivedAt},
        });
      });

  // --- Vertrauen ---

  File get _trustFile => _file('trusted_devices.json');

  /// `null` = Gerät ist noch nicht eingerichtet.
  Future<TrustState?> trust() async {
    final Map<String, Object?>? json = await readJsonFile(_trustFile);
    return json == null ? null : TrustState.fromJson(json);
  }

  Future<void> saveTrust(TrustState state) => writeJsonAtomic(_trustFile, state.toJson());

  // --- Verlauf (letzte 50, PLAN D13) ---

  File get _historyFile => _file('history.json');

  /// Neueste zuerst.
  Future<List<HistoryEntry>> history() async {
    final Map<String, Object?>? json = await readJsonFile(_historyFile);
    if (json == null) {
      return <HistoryEntry>[];
    }
    return readField<List<Object?>>(json, 'entries')
        .map(
          (Object? e) => e is Map<String, Object?>
              ? HistoryEntry.fromJson(e)
              : throw const FormatException('history: kein Objekt'),
        )
        .toList();
  }

  Future<void> addHistory(HistoryEntry entry) => _exclusive(() async {
    final List<HistoryEntry> entries = <HistoryEntry>[
      entry,
      ...await history(),
    ].take(config.historyMaxEntries).toList();
    await writeJsonAtomic(_historyFile, <String, Object?>{
      'entries': entries.map((HistoryEntry e) => e.toJson()).toList(),
    });
  });

  // --- Adressen der anderen Geräte (PROTOCOL §8; Modell: `discovery/known_addresses.dart`) ---

  File get _addressesFile => _file('addresses.json');

  Future<Map<String, Object?>?> addresses() => readJsonFile(_addressesFile);

  Future<void> saveAddresses(Map<String, Object?> json) => writeJsonAtomic(_addressesFile, json);
}
