// WHAT: Wer auf dem Direktweg Gegenüber ist und mit welchen Schlüsseln (PLAN D45, Plan F_freunde E5).
// WHY: eine Stelle: Gruppe und Freunde sprechen dasselbe Protokoll, nur die Schlüssel sind andere; jede Prüfung (hello, Manifest, Bestätigung, Absage) nimmt die Schlüssel des `Peer`, nie selbst.

import 'dart:typed_data';

import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';

/// Ein anderes Gerät: aus der eigenen Gruppe oder ein Freund.
final class Peer {
  const Peer({required this.device, required this.keys, required this.friendId});

  final TrustedDevice device;

  /// Gruppenschlüssel bzw. die aus `K_pair` abgeleiteten Schlüssel des Freundes.
  final GroupKeys keys;

  /// Freundschaft, zu der das Gerät gehört (ID des gekoppelten Geräts); `null` = eigene Gruppe.
  /// WHY eigenes Feld: ein Freund kann weitere Geräte melden (F4); alle teilen einen Schlüssel
  /// und zählen für „1 offenes Element“ zusammen.
  final String? friendId;

  bool get isFriend => friendId != null;

  String get id => device.id;
}

class Peers {
  Peers({required this.identity, required this.store, required this.friends});

  final Identity identity;
  final LocalStore store;
  final FriendBook friends;

  /// Abgeleitete Schlüssel je Freund.  WHY Zwischenspeicher: der Direkt-Server probiert bei
  /// jedem `hello` alle Freunde durch (E6); HKDF je Versuch wäre unnötige Arbeit.
  final Map<String, ({Uint8List master, GroupKeys keys})> _derived =
      <String, ({Uint8List master, GroupKeys keys})>{};

  /// Vertraute Geräte der eigenen Gruppe, ohne dieses.
  Future<List<Peer>> group() async => <Peer>[
    for (final TrustedDevice device
        in (await store.trust())?.devices.values ?? const <TrustedDevice>[])
      if (device.id != identity.deviceId) Peer(device: device, keys: identity.keys, friendId: null),
  ];

  /// Alle Geräte aller Freunde: zuerst das gekoppelte, dann die gemeldeten (F4).  Eines mit der
  /// ID eines eigenen Geräts zählt nicht.  Ein Gerät kann unter zwei Freundschaften stehen.
  /// WHY: die Kopplung lässt das nicht zu (`PairWindow.isTaken`); tritt das Gerät später der
  /// Gruppe bei, gilt es als eigenes Gerät – nie mit zwei Schlüsselsätzen zugleich.
  /// Unlesbare Liste → keine Freunde, Eintrag ins Fehlerprotokoll (PROTOCOL_FREUNDE §2).
  /// WHY nicht werfen: sonst stünde auch der Austausch der eigenen Geräte still.
  Future<List<Peer>> friendPeers() async {
    final Set<String> own = <String>{identity.deviceId, ...?(await store.trust())?.devices.keys};
    final List<Friend> all;
    try {
      all = await friends.all();
    } on FormatException catch (e, stack) {
      if (!_unreadableLogged) {
        _unreadableLogged = true;
        ErrorLog.record(e, stack, flow: 'freunde');
      }
      return const <Peer>[];
    }
    // WHY: Schlüssel entfernter Freunde nicht länger im Speicher halten als nötig.
    _derived.removeWhere(
      (String id, ({Uint8List master, GroupKeys keys}) _) => !all.any((Friend f) => f.id == id),
    );
    return <Peer>[
      for (final Friend friend in all)
        if (!own.contains(friend.id))
          for (final TrustedDevice device in <TrustedDevice>[
            friend.device,
            ...friend.devices.where((TrustedDevice d) => !own.contains(d.id) && d.id != friend.id),
          ])
            Peer(device: device, keys: await _keysOf(friend), friendId: friend.id),
    ];
  }

  /// WHY einmal: die Liste wird bei jedem `hello` gelesen; das Protokoll soll nicht überlaufen.
  bool _unreadableLogged = false;

  /// Erst die Gruppe, dann Freunde.
  Future<List<Peer>> all() async => <Peer>[...await group(), ...await friendPeers()];

  /// Gegenüber [id] in der Freundschaft [friendId] (`null` = eigene Gruppe); `null` = keines.
  /// WHY beides: ein Gerät kann zu zwei Freundschaften gehören (über Kreuz gekoppelt, Fund 5).
  Future<Peer?> find(String id, String? friendId) async => switch (friendId) {
    null => (await group()).where((Peer p) => p.id == id).firstOrNull,
    final String f =>
      (await friendPeers()).where((Peer p) => p.id == id && p.friendId == f).firstOrNull,
  };

  /// Gekoppeltes Gerät des Freundes mit dieser ID; `null` = keiner (mehr).
  Future<Peer?> friend(String id) async =>
      (await friendPeers()).where((Peer p) => p.id == id && p.friendId == id).firstOrNull;

  /// Je Freundschaft ein Eintrag (das gekoppelte Gerät).  WHY: alle Geräte eines Freundes teilen
  /// einen Schlüssel; `hello` braucht jeden Schlüssel nur einmal zu probieren.
  Future<List<Peer>> friendships() async =>
      (await friendPeers()).where((Peer p) => p.id == p.friendId).toList();

  /// IDs aller Geräte von Freunden (gekoppelte und gemeldete).
  Future<Set<String>> friendIds() async => (await friendPeers()).map((Peer p) => p.id).toSet();

  Future<GroupKeys> _keysOf(Friend friend) async {
    final ({Uint8List master, GroupKeys keys})? cached = _derived[friend.id];
    if (cached != null && constantTimeEquals(cached.master, friend.master)) {
      return cached.keys;
    }
    final GroupKeys keys = await GroupKeys.fromMaster(friend.master);
    _derived[friend.id] = (master: friend.master, keys: keys);
    return keys;
  }
}
