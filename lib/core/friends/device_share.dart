// WHAT: Liste der eigenen Geräte für einen Freund (Plan F_freunde E12, PROTOCOL_FREUNDE §4).
// WHY: der Freund kennt nur das Gerät, das gekoppelt hat; erst diese signierte Liste lässt die anderen eigenen Geräte ihn ohne neue Kopplung erreichen.

import 'dart:convert';
import 'dart:typed_data';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';

const String _tag = 'freunde';

/// Inhalt der Nachricht: [from] (gekoppeltes Gerät) meldet [to] seine weiteren Geräte.
final class FriendDeviceList {
  FriendDeviceList({
    required this.from,
    required this.to,
    required this.at,
    required this.devices,
  }) {
    if (devices.length > config.maxFriendDevices) {
      throw const FormatException('Geräteliste zu lang');
    }
    if (devices.map((TrustedDevice d) => d.id).toSet().length != devices.length) {
      throw const FormatException('Geräteliste: doppelte ID');
    }
    for (final TrustedDevice d in devices) {
      checkDeviceName(d.name);
    }
  }

  factory FriendDeviceList.fromJson(Map<String, Object?> json) => FriendDeviceList(
    from: readId(json, 'from'),
    to: readId(json, 'to'),
    at: readTime(json, 'at'),
    devices: readField<List<Object?>>(json, 'devices')
        .map(
          (Object? e) => e is Map<String, Object?>
              ? TrustedDevice.fromJson(e)
              : throw const FormatException('Geräteliste: Eintrag ist kein Objekt'),
        )
        .toList(),
  );

  final String from;
  final String to;
  final DateTime at;
  final List<TrustedDevice> devices;

  Map<String, Object?> toJson() => <String, Object?>{
    'from': from,
    'to': to,
    'at': at.millisecondsSinceEpoch,
    'devices': devices.map((TrustedDevice d) => d.toJson()).toList(),
  };
}

/// Seite des gekoppelten Geräts: schickt die Liste, sobald der Freund erreichbar ist.
class DeviceShare {
  DeviceShare({
    required this.identity,
    required this.store,
    required this.peers,
    required this.client,
    required this.reachability,
    this.clock = systemClock,
  });

  final Identity identity;
  final LocalStore store;
  final Peers peers;
  final DirectClient client;
  final Reachability reachability;
  final Clock clock;

  /// Zuletzt angenommene Liste je Freundschaft (`<ID>/<pairTag>`).  WHY Freundschaft statt ID:
  /// nach erneutem Koppeln beginnt der Freund mit leerer Liste (Fable F4).  WHY nur im Speicher: nach einem Neustart einmal mehr
  /// zu senden kostet eine Anfrage; ein gespeicherter Stand wäre eine Fehlerquelle mehr.
  final Map<String, String> _sent = <String, String>{};

  /// Allen gerade erreichbaren Freunden die aktuelle Liste anbieten.  WHY nach jedem Abruf: ändert
  /// sich die eigene Gruppe, während der Freund erreichbar bleibt, käme sonst kein Anlass.
  Future<void> offerAll() async {
    final Map<String, List<DirectRoute>> routes = reachability.routes();
    for (final Peer peer in await peers.friendships()) {
      if ((routes[peer.id] ?? const <DirectRoute>[]).isNotEmpty) {
        await offer(peer.id);
      }
    }
  }

  /// [deviceId] ist eben erreichbar geworden.  Tut nichts, wenn es kein Freund ist, den dieses
  /// Gerät gekoppelt hat, oder wenn er die aktuelle Liste schon hat.
  Future<void> offer(String deviceId) async {
    final Friend? friend = await peers.friends.byId(deviceId);
    final Peer? peer = await peers.friend(deviceId);
    if (friend == null || peer == null || friend.pairedBy != identity.deviceId) {
      return;
    }
    final List<TrustedDevice> mine =
        ((await store.trust())?.devices.values ?? const <TrustedDevice>[])
            .where((TrustedDevice d) => d.id != identity.deviceId)
            .toList()
          ..sort((TrustedDevice a, TrustedDevice b) => a.id.compareTo(b.id));
    final String fingerprint = jsonEncode(mine.map((TrustedDevice d) => d.toJson()).toList());
    final String sentKey = '$deviceId/${friend.pairTag}';
    if (_sent[sentKey] == fingerprint) {
      return;
    }
    final Uint8List sealed = await sealSigned(
      key: peer.keys.meta,
      aad: Aad.friendDevices(identity.deviceId),
      body: FriendDeviceList(
        from: identity.deviceId,
        to: deviceId,
        at: clock(),
        devices: mine,
      ).toJson(),
      signer: identity.keyPair,
    );
    for (final DirectRoute route in reachability.routes()[deviceId] ?? const <DirectRoute>[]) {
      if (await client.shareDevices(route: route, peer: peer, sealed: sealed)) {
        _sent[sentKey] = fingerprint;
        return Log.d(_tag, 'Geräteliste an $deviceId: ${mine.length} Geräte');
      }
    }
  }
}
