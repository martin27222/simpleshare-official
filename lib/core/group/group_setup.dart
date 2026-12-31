// WHAT: Einrichtung: Gruppe anlegen (erstes Gerät) oder mit dem 7-Wort-Code beitreten (PLAN §5.1, §5.2).
// WHY: eigenes Modul: läuft genau einmal je Gerät und erzeugt alles Geheime an einer Stelle.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/group/device_registry.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/group/trust.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';
import 'package:simpleshare/core/webdav/client.dart';
import 'package:simpleshare/core/webdav/local_server.dart';

/// Gründe, aus denen die Einrichtung scheitert – je einer für eine klare Meldung in der UI.
sealed class SetupException implements Exception {
  const SetupException();
}

/// Auf dem Server liegt schon eine Gruppe → stattdessen beitreten.
final class GroupExistsException extends SetupException {
  const GroupExistsException();
}

/// Auf dem Server liegt noch keine Gruppe → zuerst auf einem Gerät anlegen.
final class NoGroupException extends SetupException {
  const NoGroupException();
}

/// Code hat nicht 7 Wörter oder enthält unbekannte Wörter.
final class CodeFormatException extends SetupException {
  const CodeFormatException(this.check);

  final GroupCodeCheck check;
}

/// Code ist formal richtig, passt aber nicht zu dieser Gruppe.
final class WrongCodeException extends SetupException {
  const WrongCodeException();
}

/// `group.json` ist beschädigt oder verlangt unzulässige Parameter.
final class GroupUnreadableException extends SetupException {
  const GroupUnreadableException(this.message);

  final String message;
}

/// WebDAV-Konto öffnen.  Ein lokales Konto (ohne Server) wirft hier, wie jede Adresse ohne https:
/// Einrichten mit Code, Beitritt und Umzug brauchen einen echten Server.
WebDavClient openDav(WebDavAccount account) =>
    WebDavClient(baseUrl: account.baseUrl, user: account.user, password: account.password);

/// Server der eigenen Gruppe: WebDAV oder, ohne Konto, der Ordner [config.localServerDir] im
/// App-Datenordner [dataDir] (Plan F_freunde E1).  Räumt beim lokalen Ordner liegen gebliebene
/// Zwischendateien weg.
Future<ServerFiles> openGroupServer(
  WebDavAccount account, {
  required Directory dataDir,
  required Clock clock,
}) async {
  if (!account.isLocal) {
    return openDav(account);
  }
  final LocalServerFiles local = LocalServerFiles(
    Directory(p.join(dataDir.path, config.localServerDir)),
    clock: clock,
  );
  await local.sweepStaging();
  return local;
}

class CreatedGroup {
  const CreatedGroup({required this.identity, required this.code});

  final Identity identity;

  /// Dem Nutzer EINMAL anzeigen.  Wird nirgends gespeichert.
  final String code;
}

/// Zwischenstand beim Beitritt: Code geprüft, Geräteliste geladen, noch nichts geschrieben.
class JoinPreview {
  const JoinPreview._({
    required this.account,
    required this.master,
    required this.trusted,
    required this.pending,
  });

  final WebDavAccount account;
  final Uint8List master;

  /// Dem Nutzer zur Kontrolle zeigen; nach Bestätigung wird diesen Geräten vertraut.
  final List<DeviceRecord> trusted;
  final List<DeviceRecord> pending;
}

/// Erstes Gerät: legt Ordner, `group.json` und den eigenen Eintrag an.
/// [kdf] nur für Tests und Messungen (Spike R5) übergeben.
Future<CreatedGroup> createGroup({
  required WebDavAccount account,
  required String deviceName,
  required DevicePlatform platform,
  required LocalStore store,
  required SecretStore secrets,
  Clock clock = systemClock,
  KdfParams? kdf,
}) async {
  final ServerFiles dav = openDav(account);
  try {
    for (final String dir in ServerPaths.setupDirs) {
      await dav.mkcol(dir);
    }
    if (await dav.get(ServerPaths.groupFile, maxBytes: config.maxMetaBytes) != null) {
      throw const GroupExistsException();
    }
    final String code = generateGroupCode();
    final KdfParams params = kdf ?? KdfParams.fresh();
    final Identity identity = await _newIdentity(
      master: await deriveMaster(code, params),
      account: account,
      deviceName: deviceName,
      platform: platform,
      clock: clock,
    );
    final GroupFile group = GroupFile(
      kdf: params,
      check: await sealGroupCheck(identity.keys.check),
    );
    // WHY putIfAbsent: richten zwei Geräte gleichzeitig ein, gewinnt genau eines.
    if (!await dav.putIfAbsent(ServerPaths.groupFile, utf8Bytes(jsonEncode(group.toJson())))) {
      throw const GroupExistsException();
    }
    await _registerFirst(dav, identity, store, secrets);
    return CreatedGroup(identity: identity, code: code);
  } finally {
    dav.close();
  }
}

/// Gerät ohne Konto (Plan F_freunde E1): Gruppe nur aus diesem Gerät, Server = lokaler Ordner.
/// WHY ohne Code und ohne `group.json`: ohne gemeinsamen Server kann niemand beitreten; Argon2id
/// wäre nur Wartezeit (reines Dart, R5).  Der Gruppenschlüssel ist deshalb einfach zufällig.
/// Wiederholbar: ein abgebrochener Versuch hinterlässt nichts, der Ordner gehört nur diesem Gerät.
Future<Identity> createLocalGroup({
  required String deviceName,
  required DevicePlatform platform,
  required LocalStore store,
  required SecretStore secrets,
  required Clock clock,
}) async {
  final WebDavAccount account = WebDavAccount.local();
  final ServerFiles dav = await openGroupServer(account, dataDir: store.root, clock: clock);
  try {
    await dav.deleteDir('');
    for (final String sub in ServerPaths.setupDirs) {
      await dav.mkcol(sub);
    }
    final Identity identity = await _newIdentity(
      master: randomBytes(32),
      account: account,
      deviceName: deviceName,
      platform: platform,
      clock: clock,
    );
    await _registerFirst(dav, identity, store, secrets);
    return identity;
  } finally {
    dav.close();
  }
}

/// Erstes Gerät einer Gruppe: lässt sich selbst zu (PROTOCOL §4) und speichert sich lokal.
Future<void> _registerFirst(
  ServerFiles dav,
  Identity identity,
  LocalStore store,
  SecretStore secrets,
) async {
  final DeviceRecord record = identity.unapprovedRecord();
  await _publishRecord(
    dav,
    identity,
    record.withApproval(
      approvedBy: identity.deviceId,
      approvalSig: await identity.keyPair.sign(approvalMessage(record.id, record.publicKey)),
    ),
  );
  await _saveLocal(identity, store, secrets, trusted: const <DeviceRecord>[]);
}

/// Beitritt, Schritt 1: Code prüfen und Geräteliste holen.  Schreibt nichts.
Future<JoinPreview> beginJoin({required WebDavAccount account, required String code}) async {
  final String normalized = normalizeGroupCode(code);
  final GroupCodeCheck form = checkGroupCode(normalized);
  if (!form.isValid) {
    throw CodeFormatException(form);
  }
  final ServerFiles dav = openDav(account);
  try {
    final Uint8List? raw = await dav.get(ServerPaths.groupFile, maxBytes: config.maxMetaBytes);
    if (raw == null) {
      throw const NoGroupException();
    }
    final GroupFile group = parseGroupFile(raw);
    final Uint8List master = await deriveMaster(normalized, group.kdf);
    final GroupKeys keys = await GroupKeys.fromMaster(master);
    if (!await verifyGroupCheck(keys.check, group.check)) {
      throw const WrongCodeException();
    }
    final List<DeviceRecord> records = <DeviceRecord>[
      for (final String id in (await DeviceRegistry.listRecordIds(dav)).keys)
        ?await DeviceRegistry.fetchRecord(dav, keys.meta, id),
    ];
    final JoinEvaluation evaluation = await evaluateJoinList(records);
    return JoinPreview._(
      account: account,
      master: master,
      trusted: evaluation.trusted,
      pending: evaluation.pending,
    );
  } on GroupMissingException {
    throw const NoGroupException();
  } finally {
    dav.close();
  }
}

/// Beitritt, Schritt 2 (nach Bestätigung der Liste): eigenen Eintrag anlegen, Zustand speichern.
/// Danach fragt ein vorhandenes Gerät „zulassen?" (PLAN D3).
Future<Identity> completeJoin({
  required JoinPreview preview,
  required String deviceName,
  required DevicePlatform platform,
  required LocalStore store,
  required SecretStore secrets,
  Clock clock = systemClock,
}) async {
  final Identity identity = await _newIdentity(
    master: preview.master,
    account: preview.account,
    deviceName: deviceName,
    platform: platform,
    clock: clock,
  );
  final ServerFiles dav = openDav(preview.account);
  try {
    await _publishRecord(dav, identity, identity.unapprovedRecord());
  } finally {
    dav.close();
  }
  await _saveLocal(identity, store, secrets, trusted: preview.trusted);
  return identity;
}

/// Liest `group.json` streng.  Fehler → [GroupUnreadableException].
GroupFile parseGroupFile(Uint8List raw) {
  try {
    final Object? json = jsonDecode(utf8.decode(raw));
    if (json is Map<String, Object?>) {
      return GroupFile.fromJson(json);
    }
    throw const FormatException('kein JSON-Objekt');
  } on FormatException catch (e) {
    throw GroupUnreadableException(e.message);
  }
}

Future<Identity> _newIdentity({
  required Uint8List master,
  required WebDavAccount account,
  required String deviceName,
  required DevicePlatform platform,
  required Clock clock,
}) async => Identity.create(
  deviceId: randomId(),
  name: deviceName,
  platform: platform,
  createdAt: clock(),
  keyPair: await DeviceKeyPair.generate(),
  master: master,
  account: account,
);

Future<void> _publishRecord(ServerFiles dav, Identity identity, DeviceRecord record) async =>
    dav.put(
      ServerPaths.deviceFile(record.id),
      await DeviceRegistry.sealRecord(record, identity.keys.meta),
    );

/// Vertrauensliste (eigenes Gerät + [trusted]) und Geheimnisse ablegen.
/// WHY Geheimnisse zuletzt: erst sie machen das Gerät „eingerichtet" (Identity.load ≠ null).
Future<void> _saveLocal(
  Identity identity,
  LocalStore store,
  SecretStore secrets, {
  required List<DeviceRecord> trusted,
}) async {
  await store.saveTrust(
    TrustState(
      devices: <String, TrustedDevice>{
        for (final DeviceRecord r in trusted) r.id: TrustedDevice.fromRecord(r),
        identity.deviceId: TrustedDevice.fromRecord(identity.unapprovedRecord()),
      },
      blocked: <String>{},
      announced: <String>{},
    ),
  );
  await identity.save(secrets);
}
