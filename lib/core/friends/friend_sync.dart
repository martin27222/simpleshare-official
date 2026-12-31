// WHAT: Freundesliste auf allen eigenen Geräten (Plan F_freunde E12, PROTOCOL_FREUNDE §5): je Freund eine Datei `friends/<id>.bin` auf WebDAV, verschlüsselt mit K_meta, signiert vom schreibenden Gerät.
// WHY: ein Freund, den ein Gerät koppelt, gilt so für die ganze Gruppe – ohne neue Kopplung.

import 'dart:typed_data';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/webdav/server_files.dart';

const String _tag = 'freunde';

class FriendSync {
  FriendSync({
    required this.identity,
    required this.store,
    required this.dav,
    required this.book,
    this.clock = systemClock,
  });

  final Identity identity;
  final LocalStore store;
  final ServerFiles dav;
  final FriendBook book;
  final Clock clock;

  DateTime? _readAt;

  /// Zuletzt gelesener Stand je Datei (ETag o. ä.).  WHY: unveränderte Einträge nicht neu laden.
  final Map<String, ({String fingerprint, int? rev})> _seen =
      <String, ({String fingerprint, int? rev})>{};

  Future<void> _tail = Future<void>.value();

  /// Eigene Änderungen hochladen, dann (höchstens alle `config.friendListReadInterval`) die der
  /// anderen Geräte übernehmen.  Aufrufe laufen nacheinander.  WHY: eine Änderung während eines
  /// Laufs muss im nächsten noch hoch; zwei Läufe zugleich luden doppelt.
  Future<void> run() {
    final Future<void> result = _tail.then((_) => _run());
    // WHY: ein Fehler (Netz) darf spätere Läufe nicht blockieren; der Aufrufer sieht ihn.
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _run() async {
    final Map<String, TrustedDevice> group =
        (await store.trust())?.devices ?? const <String, TrustedDevice>{};
    // WHY ohne andere eigene Geräte nichts: niemand liest mit (Gerät ohne Konto, D44, oder allein
    // in der Gruppe); kommt ein Gerät dazu, lädt der nächste Lauf alles hoch (fehlt → neu, unten).
    if (group.keys.every((String id) => id == identity.deviceId)) {
      return;
    }
    final FriendChanges before = await book.changes();
    final bool pending = before.dirty.isNotEmpty || before.removed.isNotEmpty;
    final DateTime now = clock();
    final DateTime? last = _readAt;
    // WHY vor dem Hochladen lesen: die neue Revision baut auf der neuesten auf.
    if (pending || last == null || now.difference(last) >= config.friendListReadInterval) {
      await _read(group);
      _readAt = now;
    }
    final FriendChanges changes = await book.changes();
    if (changes.dirty.isEmpty && changes.removed.isEmpty) {
      return;
    }
    await dav.mkcol(ServerPaths.friendsDir);
    for (final String id in changes.removed) {
      final int rev = (changes.revs[id] ?? 0) + 1;
      final PairStamp? stamp = changes.graves[id];
      if (stamp == null) {
        throw StateError('Lösch-Eintrag ohne Freundschaft: $id');
      }
      await dav.put(
        ServerPaths.friendFile(id),
        await _seal(SharedFriend.removed(id: id, rev: rev, stamp: stamp)),
      );
      await book.markDeleted(id, rev);
    }
    for (final Friend friend in changes.friends.where((Friend f) => changes.dirty.contains(f.id))) {
      final int rev = (changes.revs[friend.id] ?? 0) + 1;
      await dav.put(
        ServerPaths.friendFile(friend.id),
        await _seal(SharedFriend(id: friend.id, rev: rev, friend: friend)),
      );
      await book.markUploaded(friend, rev);
    }
  }

  /// Übernimmt neuere Einträge; was dem Server fehlt oder dort älter bzw. ungültig ist, wird
  /// zum erneuten Hochladen vorgemerkt.  WHY nie „fehlt → löschen“: ein fehlender Ordner
  /// (Server-Umzug, Fehler, ausgeschlossenes Gerät) darf keinen Freund kosten (Gegenprüfung F4).
  Future<void> _read(Map<String, TrustedDevice> group) async {
    final DavListing? listing = await dav.list(ServerPaths.friendsDir);
    final Map<String, int> valid = <String, int>{};
    for (final DavEntry entry in listing?.children ?? const <DavEntry>[]) {
      if (ServerPaths.friendIdOf(entry.name) case final String id) {
        if (await _pull(id, entry, group) case final int rev) {
          valid[id] = rev;
        }
      }
    }
    // Fehlt der Ordner (`null`, z. B. nach Server-Umzug), gilt er als leer: alles neu hoch.
    // Entfernte ebenso: fehlt ihr Lösch-Eintrag, holte ein Gerät, das ihn nie sah, den Freund
    // sonst zurück (Fund 7).
    final FriendChanges after = await book.changes();
    for (final String id in <String>{
      ...after.friends.map((Friend f) => f.id),
      ...after.graves.keys,
    }) {
      final int? there = valid[id];
      if (there == null || there < (after.revs[id] ?? 0)) {
        await book.markDirty(id);
      }
    }
  }

  /// Revision des Eintrags, wenn gültig; `null` = ungültig (nur einmal gemeldet).
  Future<int?> _pull(String id, DavEntry entry, Map<String, TrustedDevice> group) async {
    final String fingerprint =
        entry.etag ?? '${entry.modified?.millisecondsSinceEpoch}-${entry.size}';
    final ({String fingerprint, int? rev})? seen = _seen[id];
    if (seen != null && seen.fingerprint == fingerprint) {
      return seen.rev;
    }
    final Uint8List? sealed = await dav.get(
      ServerPaths.friendFile(id),
      maxBytes: config.maxMetaBytes,
    );
    if (sealed == null) {
      return null;
    }
    int? rev;
    try {
      final SignedEnvelope envelope = await openSigned(
        key: identity.keys.meta,
        aad: Aad.friend(id),
        sealed: sealed,
      );
      // WHY Signatur eines eigenen Geräts: ein ausgeschlossenes Gerät kennt K_meta noch eine
      // Weile und soll keinen Freund unterschieben.  Ungültig → die anderen laden neu signiert hoch.
      bool signed = false;
      for (final TrustedDevice d in group.values) {
        signed = signed || await envelope.isSignedBy(d.publicKey);
      }
      final SharedFriend shared = SharedFriend.fromJson(envelope.body);
      if (!signed || shared.id != id || group.containsKey(id)) {
        throw const FormatException('Eintrag gehört nicht zur Gruppe');
      }
      switch (shared.friend) {
        case final Friend friend:
          await book.applyShared(friend, shared.rev);
        case null:
          await book.applyRemoved(id, shared.rev, shared.stamp!);
      }
      rev = shared.rev;
    } on CodecException catch (e) {
      Log.d(_tag, 'Freund $id auf dem Server unlesbar: ${e.message}');
    } on FormatException catch (e, stack) {
      ErrorLog.record(e, stack, flow: 'freunde');
    } on StateError catch (e, stack) {
      // Höchstzahl erreicht: dieser Eintrag fehlt hier, bis Platz ist.
      ErrorLog.record(e, stack, flow: 'freunde');
      return null; // WHY nicht merken: später erneut versuchen.
    }
    _seen[id] = (fingerprint: fingerprint, rev: rev);
    return rev;
  }

  Future<Uint8List> _seal(SharedFriend shared) => sealSigned(
    key: identity.keys.meta,
    aad: Aad.friend(shared.id),
    body: shared.toJson(),
    signer: identity.keyPair,
  );
}

/// Eintrag auf dem Server: Freund oder Lösch-Eintrag (`friend` = `null`, mit [stamp] der
/// entfernten Kopplung), mit Revision.
final class SharedFriend {
  SharedFriend({required this.id, required this.rev, required Friend this.friend}) : stamp = null {
    _check();
  }

  SharedFriend.removed({required this.id, required this.rev, required PairStamp this.stamp})
    : friend = null {
    _check();
  }

  factory SharedFriend.fromJson(Map<String, Object?> json) => switch (json['friend']) {
    null => SharedFriend.removed(
      id: readId(json, 'id'),
      rev: readField<int>(json, 'rev'),
      stamp: PairStamp.fromJson(json),
    ),
    final Map<String, Object?> f => SharedFriend(
      id: readId(json, 'id'),
      rev: readField<int>(json, 'rev'),
      friend: Friend.fromJson(f),
    ),
    _ => throw const FormatException('Freund auf dem Server: kein Objekt'),
  };

  final String id;
  final int rev;
  final Friend? friend;

  /// Nur beim Lösch-Eintrag: [Friend.stamp] der entfernten Kopplung.
  final PairStamp? stamp;

  void _check() {
    if (rev < 1 || (friend != null && friend!.id != id)) {
      throw const FormatException('Freund auf dem Server: ungültig');
    }
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'rev': rev,
    'friend': friend?.toJson(),
    ...?stamp?.toJson(),
  };
}
