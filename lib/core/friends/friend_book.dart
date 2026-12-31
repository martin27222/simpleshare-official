// WHAT: Freundesliste dieses Geräts: Gerät des Freundes + Schlüssel der Freundschaft (PLAN D45).
// WHY: im sicheren Speicher: `master` ist so geheim wie der Gruppenschlüssel – wer ihn kennt, kann sich gegenüber diesem Gerät als der Freund ausgeben (Direktweg) und seine Elemente lesen.

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';

const String _secretKey = 'friends';
// WHY 3: Lösch-Einträge mit Kennung und Zeitpunkt der Freundschaft (`PairStamp`), offene Felder
// (Gegenprüfungen 2026-12-26).
const int _formatVersion = 3;

/// Eine Kopplung: Kennung ([pairTag] = Hash von `master`) und Zeitpunkt.  WHY: bei zwei
/// verschiedenen Kopplungen derselben ID gewinnt die neuere, egal welches Gerät zuletzt schrieb
/// oder was hier offen ist (Fable F3); bei gleichem Zeitpunkt entscheidet [pairTag], damit alle
/// Geräte gleich entscheiden.  Grenze: geht die Uhr des koppelnden Geräts stark falsch, gilt die
/// falsche als neuer.
final class PairStamp implements Comparable<PairStamp> {
  const PairStamp(this.pairTag, this.addedAt);

  factory PairStamp.fromJson(Map<String, Object?> json) =>
      PairStamp(readField<String>(json, 'pair'), readTime(json, 'added'));

  final String pairTag;
  final DateTime addedAt;

  /// WHY Millisekunden: so steht der Zeitpunkt im Speicher und auf dem Server; ein frisch
  /// gekoppelter Freund trägt hier noch Mikrosekunden und gälte sonst als neuer als sein eigener
  /// Lösch-Eintrag.
  @override
  int compareTo(PairStamp other) =>
      switch (addedAt.millisecondsSinceEpoch.compareTo(other.addedAt.millisecondsSinceEpoch)) {
        0 => pairTag.compareTo(other.pairTag),
        final int c => c,
      };

  bool isNewerThan(PairStamp other) => compareTo(other) > 0;

  bool sameAs(PairStamp other) => compareTo(other) == 0;

  Map<String, Object?> toJson() => <String, Object?>{
    'pair': pairTag,
    'added': addedAt.millisecondsSinceEpoch,
  };
}

class Friend {
  Friend({
    required this.device,
    required this.master,
    required this.addedAt,
    required this.alwaysAccept,
    required this.pairedBy,
    required this.devices,
    required this.devicesAt,
  }) {
    if (master.length != 32) {
      throw const FormatException('Freund: master hat die falsche Länge');
    }
    if (devices.length > config.maxFriendDevices) {
      throw const FormatException('Freund: zu viele Geräte');
    }
  }

  factory Friend.fromJson(Map<String, Object?> json) => Friend(
    device: TrustedDevice(
      id: readId(json, 'id'),
      name: checkDeviceName(readField<String>(json, 'name')),
      platform: readEnum(json, 'platform', DevicePlatform.values),
      publicKey: readBytes(json, 'publicKey', 32),
    ),
    master: readBytes(json, 'master', 32),
    addedAt: readTime(json, 'addedAt'),
    alwaysAccept: readField<bool>(json, 'alwaysAccept'),
    pairedBy: readId(json, 'pairedBy'),
    devices: readField<List<Object?>>(json, 'devices')
        .map(
          (Object? e) => e is Map<String, Object?>
              ? TrustedDevice.fromJson(e)
              : throw const FormatException('Freund: Gerät ist kein Objekt'),
        )
        .toList(),
    devicesAt: json['devicesAt'] == null ? null : readTime(json, 'devicesAt'),
  );

  /// Gekoppeltes Gerät des Freundes; `name` ist der hier gezeigte (umbenennbar, PLAN D45).
  final TrustedDevice device;
  final Uint8List master;
  final DateTime addedAt;

  /// Elemente dieses Freundes ohne Rückfrage speichern (Plan F_freunde E10).  Neu: aus.
  final bool alwaysAccept;

  /// Eigenes Gerät, das gekoppelt hat.  WHY: nur sein Schlüssel ist dem Freund bekannt; nur es
  /// signiert dem Freund die Liste der eigenen Geräte (F4, PROTOCOL_FREUNDE §4).
  final String pairedBy;

  /// Weitere Geräte des Freundes, von [device] signiert gemeldet (ohne [device] selbst).
  final List<TrustedDevice> devices;

  /// Zeitpunkt der zuletzt übernommenen Liste; `null` = noch keine.  WHY: eine ältere Liste
  /// (wieder eingespielt) darf eine neuere nie ersetzen.
  final DateTime? devicesAt;

  String get id => device.id;

  /// Kennung dieser Freundschaft (Hash von [master]).  WHY: ein Lösch-Eintrag gilt genau für eine
  /// Kopplung; erst eine neue Kopplung (neuer Schlüssel) hebt ihn auf (PROTOCOL_FREUNDE §5).
  String get pairTag => pairTagOf(master);

  static String pairTagOf(Uint8List master) =>
      b64Encode(Uint8List.fromList(sha256.convert(master).bytes));

  PairStamp get stamp => PairStamp(pairTag, addedAt);

  /// Gezeigter Name eines Geräts dieses Freundes: gekoppeltes Gerät = Name des Freundes, weiteres
  /// Gerät = „`<Freund> (<Gerät>)`“; `null` = gehört nicht dazu.  WHY Freund voran: den Namen eines
  /// weiteren Geräts wählt der Freund selbst, auch gleich dem eines eigenen Geräts (Fund 6).
  String? labelOf(String deviceId) => deviceId == id
      ? device.name
      : switch (devices.where((TrustedDevice d) => d.id == deviceId).firstOrNull) {
          null => null,
          final TrustedDevice d => '${device.name} (${d.name})',
        };

  Friend renamed(String name) => _with(
    device: TrustedDevice(
      id: device.id,
      name: checkDeviceName(name),
      platform: device.platform,
      publicKey: device.publicKey,
    ),
  );

  Friend withAlwaysAccept(bool value) => _with(alwaysAccept: value);

  Friend withDevices(List<TrustedDevice> list, DateTime at) => _with(devices: list, devicesAt: at);

  Friend _with({
    TrustedDevice? device,
    DateTime? addedAt,
    bool? alwaysAccept,
    List<TrustedDevice>? devices,
    DateTime? devicesAt,
  }) => Friend(
    device: device ?? this.device,
    master: master,
    addedAt: addedAt ?? this.addedAt,
    alwaysAccept: alwaysAccept ?? this.alwaysAccept,
    pairedBy: pairedBy,
    devices: devices ?? this.devices,
    devicesAt: devicesAt ?? this.devicesAt,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'id': device.id,
    'name': device.name,
    'platform': device.platform.name,
    'publicKey': b64Encode(device.publicKey),
    'master': b64Encode(master),
    'addedAt': addedAt.millisecondsSinceEpoch,
    'alwaysAccept': alwaysAccept,
    'pairedBy': pairedBy,
    'devices': devices.map((TrustedDevice d) => d.toJson()).toList(),
    'devicesAt': devicesAt?.millisecondsSinceEpoch,
  };
}

/// Stand der Freundesliste mit dem, was noch zum Server muss (F4).
final class _Book {
  const _Book(this.friends, this.dirty, this.removed, this.revs, this.graves, this.pending);

  static const _Book empty = _Book(
    <Friend>[],
    <String>{},
    <String>{},
    <String, int>{},
    <String, PairStamp>{},
    <String, Pending>{},
  );

  final List<Friend> friends;

  /// Hier geändert, auf dem Server noch nicht.
  final Set<String> dirty;

  /// Hier entfernt, Lösch-Eintrag auf dem Server noch nicht geschrieben.
  final Set<String> removed;

  /// Zuletzt bekannte Revision je Eintrag auf dem Server (auch für entfernte).  WHY: ein älterer
  /// oder gleich alter Eintrag (wieder eingespielt) wird nie übernommen (PROTOCOL_FREUNDE §5).
  final Map<String, int> revs;

  /// Entfernte Freundschaften: ID → [Friend.stamp].  WHY: Entfernen gewinnt gegen jede Änderung
  /// derselben oder einer älteren Freundschaft, auch mit höherer Revision (Fund 1, Fable F3).
  final Map<String, PairStamp> graves;

  /// Hier gesetzte Felder, die noch nicht auf dem Server sind.  WHY: kommt vorher ein neuerer
  /// Stand vom Server, werden sie darauf angewendet statt verworfen (Fund 1).
  final Map<String, Pending> pending;

  _Book copy({
    List<Friend>? friends,
    Set<String>? dirty,
    Set<String>? removed,
    Map<String, int>? revs,
    Map<String, PairStamp>? graves,
    Map<String, Pending>? pending,
  }) => _Book(
    friends ?? this.friends,
    dirty ?? this.dirty,
    removed ?? this.removed,
    revs ?? this.revs,
    graves ?? this.graves,
    pending ?? this.pending,
  );
}

/// Offene Änderung des Nutzers an einem Freund; `null` = Feld nicht geändert.
final class Pending {
  const Pending({this.name, this.alwaysAccept});

  factory Pending.fromJson(Map<String, Object?> json) => Pending(
    name: json['name'] == null ? null : checkDeviceName(readField<String>(json, 'name')),
    alwaysAccept: json['alwaysAccept'] == null ? null : readField<bool>(json, 'alwaysAccept'),
  );

  final String? name;
  final bool? alwaysAccept;

  Pending merge(Pending next) =>
      Pending(name: next.name ?? name, alwaysAccept: next.alwaysAccept ?? alwaysAccept);

  Friend applyTo(Friend f) {
    final Friend named = switch (name) {
      null => f,
      final String n => f.renamed(n),
    };
    return switch (alwaysAccept) {
      null => named,
      final bool a => named.withAlwaysAccept(a),
    };
  }

  Map<String, Object?> toJson() => <String, Object?>{'name': name, 'alwaysAccept': alwaysAccept};
}

/// Was der Abgleich mit dem Server braucht.
typedef FriendChanges = ({
  List<Friend> friends,
  Set<String> dirty,
  Set<String> removed,
  Map<String, int> revs,
  Map<String, PairStamp> graves,
});

/// Liest einmal, schreibt jede Änderung sofort.  Änderungen laufen nacheinander.
/// Jede Änderung des Nutzers merkt sich die ID für den Abgleich mit dem Server (`FriendSync`).
class FriendBook {
  FriendBook(this._secrets);

  final SecretStore _secrets;
  _Book? _cache;
  Future<void> _tail = Future<void>.value();

  /// Alle Freunde, in der Reihenfolge des Hinzufügens.
  Future<List<Friend>> all() async => List<Friend>.unmodifiable((await _load()).friends);

  Future<Friend?> byId(String id) async =>
      (await _load()).friends.where((Friend f) => f.id == id).firstOrNull;

  /// Neu oder ersetzt (erneut gekoppelt → neuer Schlüssel).  Wirft [StateError] über
  /// `config.maxFriends`.
  /// Liegt hier schon eine Kopplung derselben ID (lebend oder entfernt), gilt die neue als später
  /// als sie.  WHY: geht die Uhr dieses Geräts nach, verlöre die neue Kopplung sonst gegen den
  /// eigenen Lösch-Eintrag eines anderen Geräts (Gegenprüfung Nacharbeit 4).
  Future<void> add(Friend friend) => _change((_Book b) {
    final PairStamp? before =
        b.graves[friend.id] ?? b.friends.where((Friend f) => f.id == friend.id).firstOrNull?.stamp;
    final Friend newest = before == null || friend.stamp.isNewerThan(before)
        ? friend
        : friend._with(addedAt: before.addedAt.add(const Duration(milliseconds: 1)));
    final _Book put = _put(b, newest, dirty: true);
    // WHY: neue Kopplung = neue Freundschaft; ein alter Lösch-Eintrag gilt für sie nicht.
    return put.copy(
      graves: <String, PairStamp>{...put.graves}..remove(friend.id),
      pending: <String, Pending>{...put.pending}..remove(friend.id),
    );
  });

  /// Wirft [FormatException] bei leerem oder zu langem Namen.  Unbekannte ID: nichts.
  Future<void> rename(String id, String name) async {
    checkDeviceName(name);
    await _edit(id, Pending(name: name));
  }

  /// Unbekannte ID: nichts.
  Future<void> setAlwaysAccept(String id, bool value) => _edit(id, Pending(alwaysAccept: value));

  /// Vom Freund signierte Geräteliste übernehmen (Direkt-Server).  `false` = nicht neuer als die
  /// gespeicherte oder Freund unbekannt.  WHY Vergleich hier: prüfen und speichern in einem
  /// Schritt, zwei gleichzeitige Listen können sich nicht überholen.  IDs eigener Geräte
  /// ([excluded]) fallen heraus.  Ein Gerät darf auch bei einem anderen Freund stehen.  WHY:
  /// koppeln zwei Personen je zwei Geräte über Kreuz, gehört jedes Gerät zu beiden
  /// Freundschaften (Fund 5); Gegenüber ist immer (Freundschaft, Gerät), nie nur das Gerät.
  Future<bool> setDevices(
    String id,
    List<TrustedDevice> devices,
    DateTime at, {
    required Set<String> excluded,
  }) async {
    bool taken = false;
    await _change((_Book b) {
      final Friend? found = b.friends.where((Friend f) => f.id == id).firstOrNull;
      final DateTime? before = found?.devicesAt;
      if (found == null || (before != null && !at.isAfter(before))) {
        return b;
      }
      taken = true;
      final List<TrustedDevice> clean = devices
          .where((TrustedDevice d) => d.id != id && !excluded.contains(d.id))
          .toList();
      // WHY gleiche Liste nicht hochladen: der Freund meldet sie bei jedem Start neu; jede
      // Revision ohne neuen Inhalt kostete einen Upload (Fund 2).
      final bool changed = !_sameDevices(found.devices, clean);
      return _put(b, found.withDevices(clean, at), dirty: changed);
    });
    return taken;
  }

  /// Der Freund erfährt davon nichts; seine Anfragen gehen ab jetzt ins Leere.
  /// Unbekannte ID: nichts.
  Future<void> remove(String id) => _change((_Book b) {
    final Friend? found = b.friends.where((Friend f) => f.id == id).firstOrNull;
    return found == null ? b : _bury(b, id, found.stamp).copy(removed: <String>{...b.removed, id});
  });

  // --- Abgleich mit dem Server (nur `FriendSync`) ---

  Future<FriendChanges> changes() async {
    final _Book b = await _load();
    return (friends: b.friends, dirty: b.dirty, removed: b.removed, revs: b.revs, graves: b.graves);
  }

  /// [friend] liegt als [rev] auf dem Server.  WHY „offen“ nur weg, wenn unverändert: eine
  /// Änderung während des Hochladens muss beim nächsten Mal noch hoch.
  Future<void> markUploaded(Friend friend, int rev) => _change(
    (_Book b) => b.copy(
      dirty: _same(b, friend) ? (<String>{...b.dirty}..remove(friend.id)) : b.dirty,
      pending: _same(b, friend) ? (<String, Pending>{...b.pending}..remove(friend.id)) : b.pending,
      revs: <String, int>{...b.revs, friend.id: rev},
    ),
  );

  /// Lösch-Eintrag [rev] liegt auf dem Server.
  Future<void> markDeleted(String id, int rev) => _change(
    (_Book b) => b.copy(
      removed: <String>{...b.removed}..remove(id),
      revs: <String, int>{...b.revs, id: rev},
    ),
  );

  /// Erneut hochladen (Server fehlt der Eintrag oder hat einen älteren): Freund oder, wenn
  /// entfernt, sein Lösch-Eintrag (Fund 7).
  Future<void> markDirty(String id) => _change((_Book b) {
    if (b.friends.any((Friend f) => f.id == id)) {
      return b.dirty.contains(id) ? b : b.copy(dirty: <String>{...b.dirty, id});
    }
    return b.graves.containsKey(id) && !b.removed.contains(id)
        ? b.copy(removed: <String>{...b.removed, id})
        : b;
  });

  /// Eintrag [rev] vom Server übernehmen.  Verschiedene Kopplungen derselben ID: die neuere
  /// gewinnt ([PairStamp]); ist es die hiesige (lebend oder entfernt), geht sie neu hoch.  Gleiche
  /// Kopplung: entfernt bleibt entfernt (der Lösch-Eintrag geht neu hoch); sonst nur, wenn [rev]
  /// neuer ist als die bekannte, mit hier offenen Feldern darauf und dem neueren Gerätestand.
  Future<void> applyShared(Friend friend, int rev) => _change((_Book b) {
    final Map<String, int> revs = _maxRev(b, friend.id, rev);
    final PairStamp there = friend.stamp;
    final Friend? here = b.friends.where((Friend f) => f.id == friend.id).firstOrNull;
    final PairStamp? grave = b.graves[friend.id];
    if (grave != null && !there.isNewerThan(grave)) {
      return b.copy(revs: revs, removed: <String>{...b.removed, friend.id});
    }
    if (here != null && here.stamp.isNewerThan(there)) {
      return b.copy(revs: revs, dirty: <String>{...b.dirty, friend.id});
    }
    final bool sameFriendship = here != null && here.stamp.sameAs(there);
    if (sameFriendship && rev <= (b.revs[friend.id] ?? 0)) {
      return b;
    }
    final Pending? mine = sameFriendship ? b.pending[friend.id] : null;
    final DateTime? hereAt = sameFriendship ? here.devicesAt : null;
    final DateTime? thereAt = friend.devicesAt;
    final bool keepOwnDevices = hereAt != null && (thereAt == null || hereAt.isAfter(thereAt));
    final Friend base = mine?.applyTo(friend) ?? friend;
    final Friend merged = keepOwnDevices
        ? base._with(devices: here!.devices, devicesAt: hereAt)
        : base;
    // WHY eigene neuere Liste bzw. offene Felder wieder hoch: sonst bliebe der ältere Stand stehen.
    final bool again = keepOwnDevices || mine != null;
    final _Book put = _put(b, merged, dirty: again);
    return put.copy(
      dirty: again ? put.dirty : (<String>{...put.dirty}..remove(friend.id)),
      pending: mine == null ? (<String, Pending>{...put.pending}..remove(friend.id)) : put.pending,
      graves: <String, PairStamp>{...put.graves}..remove(friend.id),
      revs: revs,
    );
  });

  /// Lösch-Eintrag [rev] für die Kopplung [stamp] vom Server (anderes eigenes Gerät hat
  /// entfernt).  Gewinnt gegen dieselbe und jede ältere Kopplung, unabhängig von der Revision.
  /// Ist hier eine neuere Kopplung (lebend oder entfernt), bleibt sie und geht neu hoch.
  Future<void> applyRemoved(String id, int rev, PairStamp stamp) => _change((_Book b) {
    final Map<String, int> revs = _maxRev(b, id, rev);
    final Friend? here = b.friends.where((Friend f) => f.id == id).firstOrNull;
    final PairStamp? grave = b.graves[id];
    if (here != null && here.stamp.isNewerThan(stamp)) {
      return b.copy(revs: revs, dirty: <String>{...b.dirty, id});
    }
    if (grave != null && grave.isNewerThan(stamp)) {
      return b.copy(revs: revs, removed: <String>{...b.removed, id});
    }
    if (here == null && grave != null && grave.sameAs(stamp) && rev <= (b.revs[id] ?? 0)) {
      return b;
    }
    return _bury(b, id, stamp).copy(revs: revs, removed: <String>{...b.removed}..remove(id));
  });

  static Map<String, int> _maxRev(_Book b, String id, int rev) => <String, int>{
    ...b.revs,
    id: rev > (b.revs[id] ?? 0) ? rev : (b.revs[id] ?? 0),
  };

  /// Freund [id] entfernen und die Kopplung [stamp] als entfernt merken.
  static _Book _bury(_Book b, String id, PairStamp stamp) => b.copy(
    friends: b.friends.where((Friend f) => f.id != id).toList(),
    dirty: <String>{...b.dirty}..remove(id),
    pending: <String, Pending>{...b.pending}..remove(id),
    graves: <String, PairStamp>{...b.graves, id: stamp},
  );

  static bool _sameDevices(List<TrustedDevice> a, List<TrustedDevice> b) =>
      jsonEncode(a.map((TrustedDevice d) => d.toJson()).toList()) ==
      jsonEncode(b.map((TrustedDevice d) => d.toJson()).toList());

  static bool _same(_Book b, Friend friend) =>
      b.friends.any((Friend f) => jsonEncode(f.toJson()) == jsonEncode(friend.toJson()));

  static _Book _put(_Book b, Friend friend, {required bool dirty}) {
    final List<Friend> others = b.friends.where((Friend f) => f.id != friend.id).toList();
    if (others.length >= config.maxFriends) {
      throw StateError('Höchstens ${config.maxFriends} Freunde');
    }
    final int at = b.friends.indexWhere((Friend f) => f.id == friend.id);
    // WHY Platz behalten: die Liste zeigt Freunde in der Reihenfolge des Hinzufügens.
    final List<Friend> next = at < 0
        ? <Friend>[...others, friend]
        : (List<Friend>.of(b.friends)..[at] = friend);
    return b.copy(
      friends: next,
      dirty: dirty ? <String>{...b.dirty, friend.id} : b.dirty,
      removed: <String>{...b.removed}..remove(friend.id),
    );
  }

  Future<void> _edit(String id, Pending edit) => _change((_Book b) {
    final Friend? found = b.friends.where((Friend f) => f.id == id).firstOrNull;
    if (found == null) {
      return b;
    }
    final Pending next = (b.pending[id] ?? const Pending()).merge(edit);
    return _put(
      b,
      edit.applyTo(found),
      dirty: true,
    ).copy(pending: <String, Pending>{...b.pending, id: next});
  });

  Future<_Book> _load() async {
    final _Book? cached = _cache;
    if (cached != null) {
      return cached;
    }
    final String? stored = await _secrets.read(_secretKey);
    return _cache = stored == null ? _Book.empty : _decode(stored);
  }

  Future<void> _change(_Book Function(_Book current) change) {
    final Future<void> result = _tail.then((_) async {
      final _Book current = await _load();
      final _Book next = change(current);
      if (identical(next, current)) {
        return;
      }
      await _secrets.write(_secretKey, _encode(next));
      _cache = next;
    });
    // WHY: ein Fehler hier darf spätere Änderungen nicht blockieren; der Aufrufer sieht ihn.
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// WHY kein Umstellen älterer Stände (auch nicht v1): Freunde gab es in keinem Release (letztes Release
  /// v0.1.109 vom 2026-12-25, F2 seit 2026-12-26).
  static _Book _decode(String stored) {
    final Object? json = jsonDecode(stored);
    if (json case {
      'v': _formatVersion,
      'friends': final List<Object?> list,
      'revs': final Map<String, Object?> revs,
      'graves': final Map<String, Object?> graves,
      'pending': final Map<String, Object?> pending,
    }) {
      final Map<String, Object?> map = json as Map<String, Object?>;
      return _Book(
        list
            .map(
              (Object? e) => e is Map<String, Object?>
                  ? Friend.fromJson(e)
                  : throw const FormatException('Freunde: Eintrag ist kein Objekt'),
            )
            .toList(),
        readIdList(map, 'dirty').toSet(),
        readIdList(map, 'removed').toSet(),
        <String, int>{
          for (final MapEntry<String, Object?>(:String key, :Object? value) in revs.entries)
            checkId(key, 'revs'): value is int && value > 0
                ? value
                : throw const FormatException('Freunde: Revision ungültig'),
        },
        <String, PairStamp>{
          for (final MapEntry<String, Object?>(:String key, :Object? value) in graves.entries)
            checkId(key, 'graves'): value is Map<String, Object?>
                ? PairStamp.fromJson(value)
                : throw const FormatException('Freunde: Lösch-Eintrag ungültig'),
        },
        <String, Pending>{
          for (final MapEntry<String, Object?>(:String key, :Object? value) in pending.entries)
            checkId(key, 'pending'): value is Map<String, Object?>
                ? Pending.fromJson(value)
                : throw const FormatException('Freunde: offene Änderung ungültig'),
        },
      );
    }
    throw const FormatException('Freunde: unbekanntes Format');
  }

  static String _encode(_Book b) => jsonEncode(<String, Object?>{
    'v': _formatVersion,
    'friends': b.friends.map((Friend f) => f.toJson()).toList(),
    'dirty': b.dirty.toList(),
    'removed': b.removed.toList(),
    'revs': b.revs,
    'graves': <String, Object?>{
      for (final MapEntry<String, PairStamp>(:String key, :PairStamp value) in b.graves.entries)
        key: value.toJson(),
    },
    'pending': <String, Object?>{
      for (final MapEntry<String, Pending>(:String key, :Pending value) in b.pending.entries)
        key: value.toJson(),
    },
  });
}
