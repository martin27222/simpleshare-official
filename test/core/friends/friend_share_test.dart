// WHAT: Freunde auf allen eigenen Geräten (Plan F_freunde E12, F4): Freundesliste über WebDAV und signierte Geräteliste an den Freund; echter Direktweg auf 127.0.0.1 zwischen zwei Welten.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/friends/device_share.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/friend_sync.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';

import '../../support/world.dart';

void main() {
  late TestWorld home;
  late TestWorld away;
  late TestDevice phone; // hat gekoppelt
  late TestDevice mac; // zweites eigenes Gerät
  late TestDevice friend; // Gerät ohne Konto

  Future<void> settle() async {
    for (int i = 0; i < 2; i++) {
      await home.settleDiscovery();
      await away.settleDiscovery();
    }
  }

  FriendSync syncOf(TestDevice d) => FriendSync(
    identity: d.identity,
    store: d.store,
    dav: d.dav,
    book: d.friends,
    clock: home.clock,
  );

  DirectRoute routeTo(TestDevice d) =>
      DirectRoute(ip: '127.0.0.1', port: d.port, kind: AddressKind.lan);

  DeviceShare shareOf(TestDevice d, {DateTime Function()? clock}) {
    d.direct.reachability.record(friend.id, routeTo(friend), ok: true);
    return DeviceShare(
      identity: d.identity,
      store: d.store,
      peers: d.peers,
      client: d.direct.client,
      reachability: d.direct.reachability,
      clock: clock ?? home.clock,
    );
  }

  setUp(() async {
    home = await TestWorld.start(now: DateTime.now().toUtc());
    away = await TestWorld.local();
    phone = await home.addDevice('Handy', direct: true);
    mac = await home.addDevice('Mac', direct: true);
    friend = await away.addDevice('Freund', direct: true);
    await befriend(phone, friend);
    for (final (TestDevice a, TestDevice b) in <(TestDevice, TestDevice)>[
      (phone, friend),
      (friend, phone),
      (mac, friend),
      (friend, mac),
    ]) {
      await a.learn(b);
      await settle();
    }
  });

  test('zweites eigenes Gerät erreicht den Freund ohne neue Kopplung', () async {
    await syncOf(phone).run();
    await syncOf(mac).run();
    final Peer? atMac = await mac.peers.friend(friend.id);
    expect(atMac, isNotNull, reason: 'Freundesliste kommt über WebDAV');
    // Vor der Geräteliste kennt der Freund den Mac nicht.
    expect(await mac.direct.client.hello(routeTo(friend), atMac!), isNull);

    await shareOf(phone).offer(friend.id);
    expect((await friend.friends.byId(phone.id))!.devices.map((TrustedDevice d) => d.id), <String>[
      mac.id,
    ]);
    expect(await mac.direct.client.hello(routeTo(friend), atMac), isNotNull);
    // WHY selbst lernen: der Freund prüft ein nur gemeldetes Gerät nicht zurück (Nacharbeit 2).
    await mac.learn(friend);

    final Uint8List data = randomBytes(2000);
    final String id = await enqueueFile(
      mac.store,
      data: Stream<List<int>>.value(data),
      name: 'foto.jpg',
      mime: 'image/jpeg',
      batchId: null,
      target: SendToFriend(friend.id),
      clock: home.clock,
    );
    await mac.sync();
    expect(await friend.received(id), data);
    expect(home.itemExists(id), isFalse);
  });

  test('nach erneutem Koppeln bekommt der Freund die Liste wieder (Fable F4)', () async {
    await syncOf(phone).run();
    await syncOf(mac).run();
    final DeviceShare share = shareOf(phone);
    await share.offer(friend.id);
    expect((await friend.friends.byId(phone.id))!.devices, hasLength(1));
    // Beide Seiten entfernen und koppeln neu: der Freund beginnt mit leerer Liste.
    await phone.friends.remove(friend.id);
    await friend.friends.remove(phone.id);
    await befriend(phone, friend);
    expect((await friend.friends.byId(phone.id))!.devices, isEmpty);
    await share.offer(friend.id);
    expect((await friend.friends.byId(phone.id))!.devices, hasLength(1));
  });

  test('nur das gekoppelte Gerät meldet die Liste; ältere Liste ersetzt keine neuere', () async {
    await syncOf(phone).run();
    await syncOf(mac).run();
    await shareOf(mac).offer(friend.id); // Mac hat nicht gekoppelt → schickt nichts
    expect((await friend.friends.byId(phone.id))!.devicesAt, isNull);

    await shareOf(phone).offer(friend.id);
    final DateTime? first = (await friend.friends.byId(phone.id))!.devicesAt;
    expect(first, isNotNull);
    await shareOf(phone, clock: () => first!.subtract(const Duration(days: 1))).offer(friend.id);
    expect((await friend.friends.byId(phone.id))!.devicesAt, first);
  });

  test('entfernt auf einem Gerät → weg auf dem anderen; umbenannt → überall', () async {
    final FriendSync atPhone = syncOf(phone);
    final FriendSync atMac = syncOf(mac);
    await atPhone.run();
    await atMac.run();
    await mac.friends.rename(friend.id, 'Ben');
    await atMac.run();
    home.advance(config.friendListReadInterval);
    await atPhone.run();
    expect((await phone.friends.byId(friend.id))!.device.name, 'Ben');

    await phone.friends.remove(friend.id);
    await atPhone.run();
    home.advance(config.friendListReadInterval);
    await atMac.run();
    expect(await mac.friends.byId(friend.id), isNull);
    // Lösch-Eintrag bleibt: ein späterer Abgleich holt den Freund nicht zurück.
    expect(home.server!.exists(ServerPaths.friendFile(friend.id)), isTrue);
    home.advance(config.friendListReadInterval);
    await atPhone.run();
    expect(await phone.friends.byId(friend.id), isNull);
  });

  test('entfernt auf einem Gerät schlägt eine ältere offene Änderung auf dem anderen', () async {
    final FriendSync atPhone = syncOf(phone);
    final FriendSync atMac = syncOf(mac);
    await atPhone.run();
    await atMac.run();
    await mac.friends.rename(friend.id, 'Ben'); // offen, Mac lädt noch nicht hoch
    await phone.friends.remove(friend.id);
    await atPhone.run();
    await atMac.run(); // liest erst (neuere Revision = gelöscht), dann ist nichts mehr offen
    expect(await mac.friends.byId(friend.id), isNull);
    home.advance(config.friendListReadInterval);
    await atPhone.run();
    expect(await phone.friends.byId(friend.id), isNull);
  });

  test(
    'entfernt am Mac bleibt entfernt, auch wenn das Handy vorher neu hochlud (Fund 1)',
    () async {
      final FriendSync atPhone = syncOf(phone);
      final FriendSync atMac = syncOf(mac);
      await atPhone.run();
      await atMac.run();
      await phone.friends.rename(friend.id, 'Ben');
      await atPhone.run(); // neuere Revision auf dem Server, der Mac kennt sie noch nicht
      await mac.friends.remove(friend.id);
      await atMac.run();
      expect(await mac.friends.byId(friend.id), isNull);
      home.advance(config.friendListReadInterval);
      await atPhone.run();
      expect(await phone.friends.byId(friend.id), isNull);
    },
  );

  test('fehlt ein Lösch-Eintrag, lädt das Gerät ihn neu hoch (Fund 7)', () async {
    final FriendSync atPhone = syncOf(phone);
    final FriendSync atMac = syncOf(mac);
    await atPhone.run();
    await phone.friends.remove(friend.id);
    await atPhone.run();
    home.server!.remove(ServerPaths.friendFile(friend.id));
    home.advance(config.friendListReadInterval);
    await atPhone.run(); // merkt: Lösch-Eintrag fehlt → vorgemerkt und hoch
    expect(home.server!.exists(ServerPaths.friendFile(friend.id)), isTrue);
    await atMac.run();
    expect(await mac.friends.byId(friend.id), isNull);
    home.advance(config.friendListReadInterval);
    await atPhone.run();
    expect(await phone.friends.byId(friend.id), isNull);
  });

  test(
    'fehlt der Ordner (z. B. nach Server-Umzug), lädt das Gerät seine Freunde neu hoch',
    () async {
      final FriendSync atPhone = syncOf(phone);
      await atPhone.run();
      home.server!.remove(ServerPaths.friendFile(friend.id));
      home.advance(config.friendListReadInterval);
      await atPhone.run();
      expect(await phone.friends.byId(friend.id), isNotNull);
      await atPhone.run(); // vorgemerkt → jetzt hoch
      expect(home.server!.exists(ServerPaths.friendFile(friend.id)), isTrue);
      await syncOf(mac).run();
      expect(await mac.friends.byId(friend.id), isNotNull);
    },
  );

  test('Eintrag auf dem Server ohne Signatur eines eigenen Geräts wird nicht übernommen', () async {
    await syncOf(phone).run();
    final Friend real = (await phone.friends.byId(friend.id))!;
    // Ein Fremder (kennt K_meta, z. B. ausgeschlossenes Gerät) legt einen Freund unter.
    final TestDevice outsider = await away.addDevice('Fremd', direct: false);
    final Friend fake = Friend.fromJson(<String, Object?>{
      ...real.toJson(),
      'id': outsider.id,
      'publicKey': b64Encode(outsider.identity.keyPair.publicKey),
    });
    home.server!.plant(
      ServerPaths.friendFile(fake.id),
      await sealSigned(
        key: phone.identity.keys.meta,
        aad: Aad.friend(fake.id),
        body: SharedFriend(id: fake.id, rev: 1, friend: fake).toJson(),
        signer: outsider.identity.keyPair,
      ),
    );
    await syncOf(mac).run();
    expect(await mac.friends.byId(outsider.id), isNull);
    expect(await mac.friends.byId(friend.id), isNotNull);
  });

  test('über Kreuz gekoppelt: ein Gerät gehört zwei Freundschaften (Fund 5)', () async {
    // Sicht des Freundes: er hat das Handy gekoppelt, ein Gerät seiner Gruppe den Mac; der Mac
    // meldet das Handy als sein weiteres Gerät.  Das Handy spricht mit dem Schlüssel der
    // Mac-Freundschaft.
    final Uint8List k2 = randomBytes(32);
    await friend.friends.add(
      Friend(
        device: (await phone.store.trust())!.devices[mac.id]!,
        master: k2,
        addedAt: home.clock(),
        alwaysAccept: false,
        pairedBy: friend.id,
        devices: const <TrustedDevice>[],
        devicesAt: null,
      ),
    );
    final TrustedDevice phoneThere = (await friend.friends.byId(phone.id))!.device;
    expect(
      await friend.friends.setDevices(
        mac.id,
        <TrustedDevice>[phoneThere],
        home.clock(),
        excluded: <String>{},
      ),
      isTrue,
    );
    expect((await friend.friends.byId(mac.id))!.labelOf(phone.id), 'Mac (${phoneThere.name})');
    final Friend old = (await phone.friends.byId(friend.id))!;
    await phone.friends.remove(friend.id);
    await phone.friends.add(
      Friend(
        device: old.device,
        master: k2,
        addedAt: home.clock(),
        alwaysAccept: false,
        pairedBy: mac.id,
        devices: const <TrustedDevice>[],
        devicesAt: null,
      ),
    );
    final Uint8List data = randomBytes(500);
    final String id = await enqueueFile(
      phone.store,
      data: Stream<List<int>>.value(data),
      name: 'a.txt',
      mime: 'text/plain',
      batchId: null,
      target: SendToFriend(friend.id),
      clock: home.clock,
    );
    await phone.sync();
    expect(await friend.received(id), data);
    expect((await friend.store.inboxEntry(id))!.friendId, mac.id, reason: 'Freundschaft des Macs');
  });

  test('gemeldete fremde Geräte-ID sperrt das Koppeln nicht (Fable F2)', () async {
    final TrustedDevice stranger = TrustedDevice(
      id: randomId(),
      name: 'Fremd',
      platform: DevicePlatform.linux,
      publicKey: randomBytes(32),
    );
    await friend.friends.setDevices(
      phone.id,
      <TrustedDevice>[stranger],
      home.clock(),
      excluded: <String>{},
    );
    expect(await friend.direct.pairing.isTaken(stranger.id), isFalse);
    expect(await friend.direct.pairing.isTaken(phone.id), isTrue);
  });
}
