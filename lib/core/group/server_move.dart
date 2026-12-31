// WHAT: Server-Umzug der Gruppe (PLAN D41, PROTOCOL §5 „Server-Umzug"): Gruppe auf einen anderen WebDAV-Server spiegeln, Hinweis auf dem alten hinterlassen, Hinweis prüfen und ihm folgen.
// WHY: eigenes Modul: Umzug ist der einzige Ablauf, der zwei Server zugleich anfasst.

import 'dart:typed_data';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/webdav/client.dart';

const String _tag = 'move';

/// Gründe, aus denen ein Umzug scheitert – je einer für eine klare Meldung in der UI.
sealed class MoveException implements Exception {
  const MoveException();
}

/// Ziel-Adresse ist keine erlaubte Server-Adresse (https, ohne Zugangsdaten in der Adresse).
final class MoveBadUrl extends MoveException {
  const MoveBadUrl();
}

/// Ziel ist der Server, auf dem die Gruppe schon liegt.
final class MoveSameServer extends MoveException {
  const MoveSameServer();
}

/// Die Gruppe ist von hier schon weggezogen → dem Hinweis folgen statt selbst umziehen.
/// WHY: ein zweiter Umzug überschriebe den neueren Stand auf dem Ziel mit dem alten.
final class MoveAlreadyMoved extends MoveException {
  const MoveAlreadyMoved();
}

/// Dieses Gerät ist noch nicht zugelassen.  WHY: sein Hinweis gälte bei den anderen nicht.
final class MoveNotApproved extends MoveException {
  const MoveNotApproved();
}

/// Auf dem Ziel liegt eine andere Gruppe (oder `group.json` ist dort unlesbar).
final class MoveForeignGroup extends MoveException {
  const MoveForeignGroup();
}

/// Auf dem Ziel liegt (noch) keine Gruppe → dort ist niemand hingezogen.
final class MoveNoGroup extends MoveException {
  const MoveNoGroup();
}

/// Auf dem alten Server liegen noch [count] Sendungen.  WHY kein Umzug: sie kämen sonst nie an
/// (Empfänger auf dem neuen Server) und der Absender sähe ein falsches Ergebnis.
final class MoveOpenItems extends MoveException {
  const MoveOpenItems(this.count);

  final int count;
}

/// In der eigenen Outbox warten noch [count] Sendungen.  WHY kein Wechsel: sie hängen am alten
/// Server (Upload, Bestätigungen); erst zustellen oder abbrechen.
final class MoveOutboxNotEmpty extends MoveException {
  const MoveOutboxNotEmpty(this.count);

  final int count;
}

/// Kontrolle nach dem Kopieren: [path] fehlt auf dem Ziel oder weicht ab.
final class MoveCopyIncomplete extends MoveException {
  const MoveCopyIncomplete(this.path);

  final String path;
}

/// Was dieses Gerät für den Umzug über sich weiß.  WHY ein Objekt: einmal zum Start gelesen
/// (Constitution: Erhebung ≠ Nutzung), nur die Outbox wird vor dem Hinweis erneut gezählt.
class MoveContext {
  const MoveContext({
    required this.identity,
    required this.trustedKeys,
    required this.selfApproved,
    required this.openOutbox,
  });

  final Identity identity;

  /// Vertraute Geräte inkl. des eigenen: Geräte-ID → öffentlicher Schlüssel.
  final Map<String, Uint8List> trustedKeys;
  final bool selfApproved;

  /// Zählt die eigenen offenen Sendungen.
  final Future<int> Function() openOutbox;
}

/// Spiegelt die Gruppe von `identity.account` nach [target], prüft die Kopie und legt danach
/// den Hinweis auf dem alten Server ab.  Gibt die Identität mit neuem Server zurück; der
/// Aufrufer speichert sie.  Wiederholbar: ein abgebrochener Umzug setzt einfach neu an.
Future<Identity> moveGroup({
  required MoveContext context,
  required WebDavAccount target,
  Clock clock = systemClock,
}) async {
  final Identity identity = context.identity;
  _checkTarget(identity, target);
  if (!context.selfApproved) {
    throw const MoveNotApproved();
  }
  await _requireEmptyOutbox(context);
  final ServerFiles from = openDav(identity.account);
  final ServerFiles to = openDav(target);
  try {
    if (await readMoveNotice(from, identity, context.trustedKeys) != null) {
      throw const MoveAlreadyMoved();
    }
    await _requireNoItems(from);
    final Uint8List group = switch (await _groupOn(from, identity)) {
      _Own(:final Uint8List bytes) => bytes,
      _ => throw const MoveNoGroup(),
    };
    for (final String dir in ServerPaths.setupDirs) {
      await to.mkcol(dir);
    }
    // WHY putIfAbsent + Prüfung: liegt dort schon eine Gruppe, muss es diese sein (Wiederholung
    // oder Rückumzug).
    if (!await to.putIfAbsent(ServerPaths.groupFile, group) &&
        await _groupOn(to, identity) is! _Own) {
      throw const MoveForeignGroup();
    }
    // WHY löschen: ein Hinweis von einem früheren Umzug weg vom Ziel (Rückumzug) schickte die
    // Geräte sonst wieder fort.  Gefahrlos, weil der alte Server oben selbst keinen trägt.
    await to.deleteFile(ServerPaths.movedFile);
    final Map<String, Uint8List> written = <String, Uint8List>{
      ServerPaths.groupFile: group,
      ...await _mirrorDir(from, to, ServerPaths.devicesDir, _isIdFile),
      ...await _mirrorDir(from, to, ServerPaths.presenceDir, _isIdFile),
      ...await _mirrorDir(from, to, ServerPaths.linksDir, _isLinkFile),
    };
    await _verify(to, written);
    // WHY erneut: während des Kopierens kann Neues entstanden sein (Teilen, andere Geräte).
    await _requireEmptyOutbox(context);
    await _requireNoItems(from);
    // WHY zuletzt: bis hier hat sich für die anderen Geräte nichts geändert.
    await from.put(
      ServerPaths.movedFile,
      await sealSigned(
        key: identity.keys.meta,
        aad: Aad.moved,
        body: ServerMoveNotice(
          url: target.baseUrl,
          from: identity.account.baseUrl,
          by: identity.deviceId,
          movedAt: clock(),
        ).toJson(),
        signer: identity.keyPair,
      ),
    );
    Log.d(_tag, 'Gruppe gespiegelt (${written.length} Dateien), Hinweis auf altem Server');
    return identity.withAccount(target, clock());
  } finally {
    from.close();
    to.close();
  }
}

/// Folgt einem Umzug: prüft, dass auf [target] diese Gruppe liegt, und nimmt den eigenen
/// Geräte- und Adressbuch-Eintrag mit.  Gibt die Identität mit neuem Server zurück; der
/// Aufrufer speichert sie.
Future<Identity> followMove({
  required MoveContext context,
  required WebDavAccount target,
  Clock clock = systemClock,
}) async {
  final Identity identity = context.identity;
  _checkTarget(identity, target);
  await _requireEmptyOutbox(context);
  final ServerFiles from = openDav(identity.account);
  final ServerFiles to = openDav(target);
  try {
    switch (await _groupOn(to, identity)) {
      case _Missing():
        throw const MoveNoGroup();
      case _Foreign():
        throw const MoveForeignGroup();
      case _Own():
        break;
    }
    // WHY mitnehmen: Zulassung oder neue Adressen nach der Kopie fehlten sonst auf dem Ziel
    // (Gerät stünde dort wieder als „wartet auf Zulassung").
    for (final String path in <String>[
      ServerPaths.deviceFile(identity.deviceId),
      ServerPaths.presenceFile(identity.deviceId),
    ]) {
      final Uint8List? own = await from.get(path, maxBytes: config.maxMetaBytes);
      if (own != null) {
        await to.put(path, own);
      }
    }
    return identity.withAccount(target, clock());
  } finally {
    from.close();
    to.close();
  }
}

/// Liest den Hinweis auf [dav] (dem aktuellen Server von [identity]) und prüft ihn.
Future<ServerMoveNotice?> readMoveNotice(
  ServerFiles dav,
  Identity identity,
  Map<String, Uint8List> trustedKeys,
) async {
  final Uint8List? sealed = await dav.get(ServerPaths.movedFile, maxBytes: config.maxMetaBytes);
  return sealed == null ? null : checkMoveNotice(sealed, identity, trustedKeys);
}

/// Gültig nur, wenn: lesbar, von einem Gerät aus [trustedKeys] signiert, für den aktuellen
/// Server ausgestellt (`from`), mit anderem Ziel und nicht älter als der eigene Wechsel hierher.
/// WHY je Aufruf mit dem Vertrauen von jetzt: ein später gesperrtes Gerät lenkt niemanden um.
/// `null` = ungültig.
Future<ServerMoveNotice?> checkMoveNotice(
  Uint8List sealed,
  Identity identity,
  Map<String, Uint8List> trustedKeys,
) async {
  try {
    final SignedEnvelope envelope = await openSigned(
      key: identity.keys.meta,
      aad: Aad.moved,
      sealed: sealed,
    );
    final ServerMoveNotice notice = ServerMoveNotice.fromJson(envelope.body);
    final Uint8List? key = trustedKeys[notice.by];
    final DateTime? since = identity.serverSince;
    final String? reason = switch (notice) {
      _ when key == null || !await envelope.isSignedBy(key) => 'nicht von vertrautem Gerät',
      _ when !sameServerUrl(notice.from, identity.account.baseUrl) => 'für anderen Server',
      _ when sameServerUrl(notice.url, identity.account.baseUrl) => 'zeigt hierher',
      _ when since != null && notice.movedAt.isBefore(since.subtract(config.moveNoticeSkew)) =>
        'älter als eigener Wechsel',
      _ => null,
    };
    if (reason == null) {
      return notice;
    }
    Log.d(_tag, 'Umzugs-Hinweis ignoriert: $reason');
  } on CodecException catch (e) {
    Log.d(_tag, 'Umzugs-Hinweis nicht lesbar: ${e.failure.name}');
  } on FormatException catch (e) {
    Log.d(_tag, 'Umzugs-Hinweis ungültig: ${e.message}');
  }
  return null;
}

void _checkTarget(Identity identity, WebDavAccount target) {
  try {
    checkMoveUrl(target.baseUrl);
  } on FormatException {
    throw const MoveBadUrl();
  }
  if (identity.account.sameServer(target)) {
    throw const MoveSameServer();
  }
}

Future<void> _requireEmptyOutbox(MoveContext context) async {
  final int count = await context.openOutbox();
  if (count > 0) {
    throw MoveOutboxNotEmpty(count);
  }
}

Future<void> _requireNoItems(ServerFiles from) async {
  final int open = (await from.list(ServerPaths.itemsDir))?.children.length ?? 0;
  if (open > 0) {
    throw MoveOpenItems(open);
  }
}

/// Stand von `group.json` auf einem Server aus Sicht dieser Gruppe.
sealed class _GroupState {
  const _GroupState();
}

final class _Missing extends _GroupState {
  const _Missing();
}

final class _Foreign extends _GroupState {
  const _Foreign();
}

final class _Own extends _GroupState {
  const _Own(this.bytes);

  final Uint8List bytes;
}

Future<_GroupState> _groupOn(ServerFiles dav, Identity identity) async {
  final Uint8List? raw = await dav.get(ServerPaths.groupFile, maxBytes: config.maxMetaBytes);
  if (raw == null) {
    return const _Missing();
  }
  try {
    return await verifyGroupCheck(identity.keys.check, parseGroupFile(raw).check)
        ? _Own(raw)
        : const _Foreign();
  } on GroupUnreadableException catch (e) {
    Log.d(_tag, 'group.json unlesbar: ${e.message}');
    return const _Foreign();
  }
}

bool _isIdFile(String name) => ServerPaths.deviceIdOf(name) != null;

bool _isLinkFile(String name) =>
    ServerPaths.linkIdOf(name) != null || ServerPaths.linkPendingIdOf(name) != null;

/// Macht die Protokoll-Dateien von [dir] auf [to] gleich denen auf [from]: kopieren, was dort
/// liegt; löschen, was nur auf [to] liegt.  Gibt Pfad → geschriebene Bytes.
/// WHY löschen: beim Rückumzug lägen sonst gesperrte Geräte oder widerrufene Links wieder da.
/// WHY Filter: nur Dateien, die das Protokoll kennt – nie den Umzugs-Hinweis oder Fremdes.
Future<Map<String, Uint8List>> _mirrorDir(
  ServerFiles from,
  ServerFiles to,
  String dir,
  bool Function(String name) accept,
) async {
  Set<String> names(DavListing? listing) => <String>{
    for (final DavEntry e in listing?.children ?? const <DavEntry>[])
      if (!e.isCollection && accept(e.name)) e.name,
  };
  final Set<String> source = names(await from.list(dir));
  await to.mkcol(dir);
  final Map<String, Uint8List> written = <String, Uint8List>{};
  for (final String name in source) {
    final String path = '$dir/$name';
    // WHY Grenze der Metadaten: alle Leser dieser Dateien (Geräteliste, Adressbuch, Links)
    // nehmen nicht mehr an; Größeres wäre ohnehin unbrauchbar.
    final Uint8List? bytes = await from.get(path, maxBytes: config.maxMetaBytes);
    // WHY überspringen: zwischen Liste und Lesen gelöscht (z. B. abgelaufener Link).
    if (bytes != null) {
      await to.put(path, bytes);
      written[path] = bytes;
    }
  }
  for (final String stale in names(await to.list(dir)).difference(source)) {
    await to.deleteFile('$dir/$stale');
  }
  return written;
}

/// Liest jede geschriebene Datei auf dem Ziel zurück und vergleicht sie.
/// WHY nicht nur Status-Codes: erst die gelesenen Bytes belegen, dass der Server sie hat.
/// WHY gegen die geschriebenen Bytes statt neu vom alten Server: ein Gerät kann dort
/// inzwischen sein Adressbuch erneuert haben; das ist kein Fehler der Kopie.
Future<void> _verify(ServerFiles to, Map<String, Uint8List> written) async {
  for (final MapEntry<String, Uint8List> file in written.entries) {
    final Uint8List? copy = await to.get(file.key, maxBytes: config.maxMetaBytes);
    if (copy == null || !constantTimeEquals(file.value, copy)) {
      throw MoveCopyIncomplete(file.key);
    }
  }
}
