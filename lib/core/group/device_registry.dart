// WHAT: Geräteliste auf dem Server lesen, Vertrauen fortschreiben, neue Geräte zulassen oder sperren.
// WHY: getrennt von `trust.dart`: dort die Regel (ohne Netz), hier nur Holen, Speichern, Ausführen.

import 'dart:typed_data';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/group/server_move.dart';
import 'package:simpleshare/core/group/trust.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/webdav/client.dart';

const String _tag = 'devices';

/// Stand der Geräteliste nach einem Abgleich.
class DeviceView {
  const DeviceView({
    required this.trusted,
    required this.pending,
    required this.newlyPending,
    required this.selfApproved,
    required this.moved,
  });

  /// Vertraute Geräte inkl. des eigenen.
  final Map<String, TrustedDevice> trusted;

  /// Warten auf „zulassen?".
  final List<DeviceRecord> pending;

  /// Davon noch nicht gemeldet → jetzt benachrichtigen.
  final List<DeviceRecord> newlyPending;

  /// Der eigene Eintrag ist von einem vertrauten Gerät zugelassen.
  final bool selfApproved;

  /// Die Gruppe ist auf einen anderen Server umgezogen (PLAN D41); `null` = nein.
  final ServerMoveNotice? moved;
}

/// Gerät ist nicht eingerichtet oder die Gruppe fehlt auf dem Server.
class GroupMissingException implements Exception {
  const GroupMissingException(this.message);

  final String message;

  @override
  String toString() => 'GroupMissingException: $message';
}

class _CachedRecord {
  const _CachedRecord(this.fingerprint, this.record);

  final String fingerprint;

  /// `null` = Datei war nicht lesbar (falscher Schlüssel, falsches Format).
  final DeviceRecord? record;
}

class _DeviceListing {
  const _DeviceListing({required this.records, required this.moved});

  /// Geräte-ID → Änderungsmerkmal.
  final Map<String, String> records;

  /// Änderungsmerkmal des Umzugs-Hinweises; `null` = keiner.
  final String? moved;
}

class DeviceRegistry {
  DeviceRegistry({required this.dav, required this.store, required this.identity});

  final ServerFiles dav;
  final LocalStore store;
  final Identity identity;

  /// WHY Zwischenspeicher: je Abruf nur die geänderten Einträge laden.
  final Map<String, _CachedRecord> _cache = <String, _CachedRecord>{};

  /// Zuletzt gelesener Umzugs-Hinweis mit Änderungsmerkmal.
  ({String fingerprint, Uint8List? sealed})? _moved;

  static Future<Uint8List> sealRecord(DeviceRecord record, Uint8List metaKey) =>
      sealJson(key: metaKey, aad: Aad.device(record.id), json: record.toJson());

  /// Liest einen Eintrag.  `null`, wenn er fehlt oder nicht zu Schlüssel/ID passt.
  static Future<DeviceRecord?> fetchRecord(ServerFiles dav, Uint8List metaKey, String id) async {
    final Uint8List? sealed = await dav.get(
      ServerPaths.deviceFile(id),
      maxBytes: config.maxMetaBytes,
    );
    if (sealed == null) {
      return null;
    }
    try {
      final DeviceRecord record = DeviceRecord.fromJson(
        await openJson(key: metaKey, aad: Aad.device(id), sealed: sealed),
      );
      // AAD bindet die Datei schon an die ID; der Inhalt muss dazu passen.
      return record.id == id ? record : null;
    } on CodecException catch (e) {
      Log.d(_tag, 'Eintrag $id nicht lesbar: ${e.failure.name}');
    } on FormatException catch (e) {
      Log.d(_tag, 'Eintrag $id ungültig: ${e.message}');
    }
    return null;
  }

  /// IDs aller Einträge im Geräte-Ordner mit Änderungsmerkmal.
  static Future<Map<String, String>> listRecordIds(ServerFiles dav) async =>
      (await _listDevices(dav)).records;

  static Future<_DeviceListing> _listDevices(ServerFiles dav) async {
    final DavListing? listing = await dav.list(ServerPaths.devicesDir);
    if (listing == null) {
      throw const GroupMissingException('Geräte-Ordner fehlt auf dem Server');
    }
    String fingerprint(DavEntry e) => e.etag ?? '${e.modified?.millisecondsSinceEpoch}-${e.size}';
    return _DeviceListing(
      records: <String, String>{
        for (final DavEntry entry in listing.children)
          if (ServerPaths.deviceIdOf(entry.name) case final String id) id: fingerprint(entry),
      },
      moved: listing.children
          .where((DavEntry e) => e.name == ServerPaths.movedName)
          .map(fingerprint)
          .firstOrNull,
    );
  }

  /// Gleicht die Geräteliste ab: geänderte Einträge laden, Vertrauen fortschreiben.
  Future<DeviceView> refresh() async {
    final _DeviceListing listing = await _listDevices(dav);
    final Map<String, String> remote = listing.records;
    _cache.removeWhere((String id, _) => !remote.containsKey(id));
    for (final MapEntry<String, String> entry in remote.entries) {
      if (_cache[entry.key]?.fingerprint != entry.value) {
        _cache[entry.key] = _CachedRecord(
          entry.value,
          await fetchRecord(dav, identity.keys.meta, entry.key),
        );
      }
    }
    if (_cache[identity.deviceId]?.record == null) {
      // Eigener Eintrag fehlt (z. B. von Hand gelöscht) → neu anlegen, ohne Zulassung.
      // Bereits verbundene Geräte kennen den Schlüssel weiter; nur neue müssen neu zulassen.
      await _publish(identity.unapprovedRecord());
    }
    final List<DeviceRecord> records = _cache.values
        .map((_CachedRecord c) => c.record)
        .nonNulls
        .toList();
    final TrustState trust = await _trust();
    final TrustEvaluation evaluation = await evaluateTrust(
      selfId: identity.deviceId,
      trustedKeys: <String, Uint8List>{
        for (final TrustedDevice d in trust.devices.values) d.id: d.publicKey,
      },
      blocked: trust.blocked,
      records: records,
    );
    for (final DeviceRecord conflict in evaluation.conflicts) {
      Log.d(_tag, 'Eintrag ${conflict.id} trägt einen anderen Schlüssel als bekannt → ignoriert');
    }
    final Map<String, TrustedDevice> devices = <String, TrustedDevice>{
      ...trust.devices,
      for (final DeviceRecord r in evaluation.adopt) r.id: TrustedDevice.fromRecord(r),
      // Namen vertrauter Geräte nachziehen (Schlüssel gleich, sonst wäre es ein Konflikt).
      for (final DeviceRecord r in records)
        if (trust.devices.containsKey(r.id) && !evaluation.conflicts.contains(r))
          r.id: TrustedDevice.fromRecord(r),
    };
    final Set<String> pendingIds = evaluation.pending.map((DeviceRecord r) => r.id).toSet();
    await store.saveTrust(
      TrustState(devices: devices, blocked: trust.blocked, announced: pendingIds),
    );
    final ServerMoveNotice? moved = await _moveNotice(listing.moved, devices);
    return DeviceView(
      trusted: devices,
      pending: evaluation.pending,
      newlyPending: evaluation.pending
          .where((DeviceRecord r) => !trust.announced.contains(r.id))
          .toList(),
      selfApproved: evaluation.selfApproved,
      moved: moved,
    );
  }

  /// Umzugs-Hinweis (PLAN D41).  Geladen nur bei geändertem Merkmal, geprüft bei jedem Abgleich.
  /// WHY je Abgleich prüfen: gilt nur, solange der Unterzeichner vertraut ist.
  Future<ServerMoveNotice?> _moveNotice(
    String? fingerprint,
    Map<String, TrustedDevice> trusted,
  ) async {
    if (fingerprint == null) {
      _moved = null;
      return null;
    }
    if (_moved?.fingerprint != fingerprint) {
      _moved = (
        fingerprint: fingerprint,
        sealed: await dav.get(ServerPaths.movedFile, maxBytes: config.maxMetaBytes),
      );
    }
    final Uint8List? sealed = _moved?.sealed;
    return sealed == null
        ? null
        : checkMoveNotice(sealed, identity, <String, Uint8List>{
            for (final TrustedDevice d in trusted.values) d.id: d.publicKey,
          });
  }

  /// Lässt genau den Eintrag zu, den der Nutzer gesehen hat ([shown] inkl. Prüfcode).
  /// WHY der gezeigte Eintrag statt „aktueller Stand vom Server": zwischen Anzeige und
  /// Tipp könnte jemand den Eintrag gegen einen mit anderem Schlüssel tauschen.
  Future<void> approve(DeviceRecord shown) async {
    final TrustState trust = await _trust();
    final TrustedDevice? known = trust.devices[shown.id];
    if (known != null && !constantTimeEquals(known.publicKey, shown.publicKey)) {
      throw StateError('Gerät ${shown.id} ist mit anderem Schlüssel bekannt');
    }
    final Uint8List signature = await identity.keyPair.sign(
      approvalMessage(shown.id, shown.publicKey),
    );
    await _publish(shown.withApproval(approvedBy: identity.deviceId, approvalSig: signature));
    await store.saveTrust(
      TrustState(
        devices: <String, TrustedDevice>{
          ...trust.devices,
          shown.id: TrustedDevice.fromRecord(shown),
        },
        blocked: trust.blocked.difference(<String>{shown.id}),
        announced: trust.announced.difference(<String>{shown.id}),
      ),
    );
  }

  /// Lehnt ein wartendes Gerät ab: nie erneut fragen (PROTOCOL §5).
  Future<void> block(String deviceId) async {
    final TrustState trust = await _trust();
    if (trust.devices.containsKey(deviceId)) {
      throw StateError('Gerät $deviceId ist bereits vertraut');
    }
    await store.saveTrust(
      TrustState(
        devices: trust.devices,
        blocked: <String>{...trust.blocked, deviceId},
        announced: trust.announced,
      ),
    );
  }

  Future<void> _publish(DeviceRecord record) async {
    await dav.put(ServerPaths.deviceFile(record.id), await sealRecord(record, identity.keys.meta));
    // Merkmal unbekannt → beim nächsten Abgleich neu laden.
    _cache[record.id] = _CachedRecord('', record);
  }

  Future<TrustState> _trust() async =>
      await store.trust() ?? (throw const GroupMissingException('Gerät ist nicht eingerichtet'));
}
