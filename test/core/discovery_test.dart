// WHAT: Finden (PLAN D22, D23, D26; PROTOCOL §7): Adressregeln, bekannte Adressen, Adressbuch, Bescheid sagen, Scan.  Jede Methode endet in einem echten `hello` zwischen zwei Instanzen.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';

import '../support/world.dart';

const PeerPolicy live = PeerPolicy(allowLoopback: false);

void main() {
  group('Adressregeln (PLAN D26)', () {
    IpClass classOf(String ip) => classifyIp(InternetAddress(ip));

    test('private Bereiche werden erkannt, alles andere ist „other"', () {
      expect(<String>['10.1.2.3', '172.16.0.1', '172.31.255.255', '192.168.1.1'].map(classOf), {
        IpClass.lan,
      });
      expect(<String>['100.64.0.1', '100.127.255.255'].map(classOf), {IpClass.tailnet});
      expect(classOf('169.254.1.1'), IpClass.linkLocal);
      expect(classOf('127.0.0.1'), IpClass.loopback);
      expect(
        <String>[
          '8.8.8.8',
          '172.15.255.255',
          '172.32.0.1',
          '100.63.255.255',
          '100.128.0.1',
          '192.169.0.1',
          '0.0.0.0',
          '255.255.255.255',
        ].map(classOf),
        {IpClass.other},
      );
    });

    test('IPv6 ist nie erlaubt – auch nicht die privaten Bereiche', () {
      expect(<String>['::1', 'fe80::1', 'fd00::1', '::ffff:192.168.1.1'].map(classOf), {
        IpClass.other,
      });
    });

    test('Loopback nur, wenn ausdrücklich erlaubt (Tests)', () {
      expect(live.kindOfText('127.0.0.1'), isNull);
      expect(testPolicy.kindOfText('127.0.0.1'), AddressKind.lan);
    });

    test('Art des Wegs: LAN, Tailnet oder gar nicht', () {
      expect(live.kindOfText('192.168.1.7'), AddressKind.lan);
      expect(live.kindOfText('169.254.3.4'), AddressKind.lan);
      expect(live.kindOfText('100.100.1.1'), AddressKind.tailnet);
      expect(live.kindOfText('8.8.8.8'), isNull);
    });

    test('Text, der keine IP-Adresse ist, wird nie angesprochen', () {
      for (final String text in <String>[
        '',
        'mac.local',
        'example.com',
        '192.168.1',
        '1.2.3.4.5',
      ]) {
        expect(live.kindOfText(text), isNull, reason: text);
      }
    });

    test('Scan-Ziele: die 254 Adressen des eigenen /24-Netzes ohne die eigene', () {
      final List<String> targets = live.scanTargets(
        <String>['192.168.1.7'],
        exclude: <String>{'192.168.1.7'},
      );
      expect(targets, hasLength(253));
      expect(targets.first, '192.168.1.1');
      expect(targets.last, '192.168.1.254');
      expect(targets, isNot(contains('192.168.1.7')));
    });

    test('Scan-Ziele: nie Tailnet, nie öffentlich, nie link-local, kein Netz doppelt', () {
      expect(
        live.scanTargets(<String>['100.100.1.1', '8.8.8.8', '169.254.1.1', 'quatsch']),
        isEmpty,
      );
      expect(live.scanTargets(<String>['10.0.0.1', '10.0.0.99', '10.0.1.1']), hasLength(2 * 254));
    });

    test('Empfang offen nur auf dem Weg, an dem gelauscht wird (Keep-Alive, D27)', () {
      const List<String> tailnetOnly = <String>['100.64.0.2'];
      expect(live.listensFor('192.168.1.5', tailnetOnly), isFalse);
      expect(live.listensFor('100.100.1.1', tailnetOnly), isTrue);
      expect(live.listensFor('192.168.1.5', <String>['192.168.1.2', '100.64.0.2']), isTrue);
      expect(live.listensFor('100.100.1.1', <String>['192.168.1.2']), isFalse);
      expect(live.listensFor('192.168.1.5', const <String>[]), isFalse);
      expect(live.listensFor('8.8.8.8', <String>['192.168.1.2']), isFalse);
    });
  });

  group('Eingabe einer Adresse (PLAN D23)', () {
    test('einzelne Adresse: Art steht in der Adresse', () {
      expect(switch (live.parseInput(' 192.168.1.20 ')) {
        SingleAddress(:final String ip, :final AddressKind kind) => '$ip $kind',
        _ => null,
      }, '192.168.1.20 ${AddressKind.lan}');
      expect((live.parseInput('100.64.0.5')! as SingleAddress).kind, AddressKind.tailnet);
    });

    test('Bereich `a.b.c.*`: nur LAN, nur letzte Stelle', () {
      expect((live.parseInput('192.168.1.*')! as AddressRange).prefix, '192.168.1');
      expect((live.parseInput('10.0.0.*')! as AddressRange).seed, '10.0.0.1');
      for (final String bad in <String>[
        '100.64.0.*', // Tailnet: nie durchsuchen
        '8.8.8.*', // öffentlich
        '192.168.*',
        '192.168.*.*',
        '192.168.1.2*',
        '*',
        '192.168.1.300',
        'mac.local',
        '',
        '127.0.0.*', // Loopback nur in Tests
      ]) {
        expect(live.parseInput(bad), isNull, reason: bad);
      }
      expect(testPolicy.parseInput('127.0.0.*'), isA<AddressRange>());
    });
  });

  group('Bekannte Adressen (PLAN D23)', () {
    DirectRoute lan(String ip, [int port = 5000]) =>
        DirectRoute(ip: ip, port: port, kind: AddressKind.lan);
    final DateTime t0 = DateTime.utc(2026, 3, 1, 12);

    test('bestätigte LAN-Adresse steht vorn; gemerkt werden die letzten 5, keine doppelt', () {
      DeviceAddresses addresses = DeviceAddresses.none;
      for (int i = 1; i <= 7; i++) {
        addresses = addresses.withVerified(lan('192.168.1.$i'), t0);
      }
      addresses = addresses.withVerified(lan('192.168.1.5', 6000), t0);
      expect(addresses.lan, <String>[
        '192.168.1.5',
        '192.168.1.7',
        '192.168.1.6',
        '192.168.1.4',
        '192.168.1.3',
      ]);
      expect(addresses.lan, hasLength(config.maxLanAddresses));
      expect(addresses.port, 6000);
    });

    test('Zeitpunkt der Bestätigung wird je Adresse gemerkt und mit der Adresse vergessen', () {
      final DateTime t1 = t0.add(const Duration(hours: 1));
      DeviceAddresses addresses = DeviceAddresses.none
          .withVerified(lan('192.168.1.1'), t0)
          .withVerified(lan('192.168.1.2'), t0)
          .withVerified(lan('192.168.1.1'), t1);
      expect(addresses.confirmedAt, <String, DateTime>{'192.168.1.1': t1, '192.168.1.2': t0});
      for (int i = 3; i <= 7; i++) {
        addresses = addresses.withVerified(lan('192.168.1.$i'), t1);
      }
      // 192.168.1.1 und .2 sind aus den letzten 5 gefallen → ihr Zeitpunkt auch.
      expect(addresses.confirmedAt.keys, isNot(contains('192.168.1.2')));
      expect(addresses.confirmedAt.keys, isNot(contains('192.168.1.1')));
      // Feste Adresse behält ihren Zeitpunkt, auch wenn sie aus der LAN-Liste fällt.
      final DeviceAddresses fixed = DeviceAddresses.none
          .withFixed(<String>['10.0.0.2'])
          .withVerified(lan('10.0.0.2'), t0);
      expect(fixed.withFixed(<String>['10.0.0.2']).confirmedAt['10.0.0.2'], t0);
    });

    test('`addresses.json` aus v0.1.12 (ohne Zeitpunkte) wird gelesen', () {
      final Map<String, Object?> json =
          DeviceAddresses.none.withVerified(lan('192.168.1.3'), t0).toJson()..remove('confirmedAt');
      final DeviceAddresses back = DeviceAddresses.fromJson(json);
      expect(back.lan, <String>['192.168.1.3']);
      expect(back.confirmedAt, isEmpty);
    });

    test('Tailnet-Adresse: genau eine, die neue ersetzt die alte', () {
      final DeviceAddresses addresses = DeviceAddresses.none
          .withVerified(
            const DirectRoute(ip: '100.100.1.1', port: 5000, kind: AddressKind.tailnet),
            t0,
          )
          .withVerified(
            const DirectRoute(ip: '100.100.1.2', port: 5000, kind: AddressKind.tailnet),
            t0,
          );
      expect(addresses.tailnet, '100.100.1.2');
      expect(addresses.lan, isEmpty);
    });

    test('Adressbuch-Eintrag: nur erlaubte Adressen; die Art bestimmt dieses Gerät selbst', () {
      final Presence presence = Presence(
        deviceId: 'a' * 32,
        port: 4711,
        addrs: const <PresenceAddress>[
          // Öffentlich, als „lan" ausgegeben → fällt weg.
          PresenceAddress(ip: '8.8.8.8', kind: AddressKind.lan),
          // Tailnet-Adresse, als „lan" ausgegeben → zählt als Tailnet.
          PresenceAddress(ip: '100.100.1.1', kind: AddressKind.lan),
          PresenceAddress(ip: '192.168.1.9', kind: AddressKind.lan),
        ],
        updatedAt: DateTime.utc(2026, 1, 2),
      );
      final DeviceAddresses addresses = DeviceAddresses.none
          .withVerified(lan('192.168.1.3'), t0)
          .withPresence(presence, live);
      expect(addresses.lan, <String>['192.168.1.9', '192.168.1.3']);
      expect(addresses.tailnet, '100.100.1.1');
      expect(addresses.port, 4711);
      expect(addresses.presenceAt, DateTime.utc(2026, 1, 2));
    });

    test('ansprechbar: feste Adressen, Tailnet, LAN – ohne bekannten Port der Standard-Port', () {
      const DeviceAddresses addresses = DeviceAddresses(
        port: null,
        fixed: <String>['192.168.1.50', '8.8.8.8'],
        tailnet: '100.100.1.1',
        lan: <String>['192.168.1.50', '192.168.1.9'],
        presenceAt: null,
        confirmedAt: <String, DateTime>{},
      );
      expect(addresses.candidates(live), <DirectRoute>[
        lan('192.168.1.50', config.directDefaultPort),
        const DirectRoute(
          ip: '100.100.1.1',
          port: config.directDefaultPort,
          kind: AddressKind.tailnet,
        ),
        lan('192.168.1.9', config.directDefaultPort),
      ]);
    });

    test('`addresses.json`: schreiben und lesen ergibt dasselbe; Kaputtes wird abgelehnt', () {
      final KnownAddresses known = KnownAddresses.empty
          .withDevice(
            'a' * 32,
            DeviceAddresses.none
                .withFixed(<String>['10.0.0.2'])
                .withVerified(lan('192.168.1.3'), t0),
          )
          .withPublished(
            PublishedPresence(port: 5000, ips: <String>['10.0.0.1'], at: DateTime.utc(2026)),
          );
      final KnownAddresses back = KnownAddresses.fromJson(known.toJson());
      expect(back.toJson(), known.toJson());
      expect(back.of('a' * 32).fixed, <String>['10.0.0.2']);
      expect(back.of('b' * 32).candidates(live), isEmpty);
      expect(
        () => KnownAddresses.fromJson(<String, Object?>{
          'devices': <String, Object?>{
            'a' * 32: <String, Object?>{'port': 70000, 'fixed': <Object?>[], 'lan': <Object?>[]},
          },
        }),
        throwsFormatException,
      );
      expect(
        () => KnownAddresses.fromJson(<String, Object?>{
          'devices': <String, Object?>{'../x': <String, Object?>{}},
        }),
        throwsFormatException,
      );
    });
  });

  group('Erreichbarkeit: nur Fakten (PLAN D22)', () {
    test('erreichbar gilt 2 min nach einem erfolgreichen `hello`, danach nicht mehr', () {
      DateTime now = DateTime.utc(2026);
      final Reachability reachability = Reachability(clock: () => now);
      const DirectRoute route = DirectRoute(ip: '192.168.1.3', port: 5000, kind: AddressKind.lan);
      reachability.record('mac', route, ok: true);
      expect(reachability.routes()['mac'], <DirectRoute>[route]);
      now = now.add(config.reachableMaxAge);
      expect(reachability.isFresh('mac', route), isTrue);
      now = now.add(const Duration(seconds: 1));
      expect(reachability.isFresh('mac', route), isFalse);
      expect(reachability.routes()['mac'], isEmpty);
    });

    test('ein gescheiterter Versuch nimmt den Weg sofort heraus', () {
      final Reachability reachability = Reachability(clock: () => DateTime.utc(2026));
      const DirectRoute route = DirectRoute(ip: '192.168.1.3', port: 5000, kind: AddressKind.lan);
      reachability.record('mac', route, ok: true);
      reachability.reportFailure('mac', route);
      expect(reachability.routes()['mac'], isEmpty);
      expect(reachability.checks('mac').single.ok, isFalse);
    });
  });

  group('Finden mit zwei Instanzen', () {
    late TestWorld world;
    late TestDevice mac;
    late TestDevice phone;
    late TestDevice tablet;

    setUp(() async {
      world = await TestWorld.start();
      mac = await world.addDevice('Mac', direct: true);
      phone = await world.addDevice('Handy', direct: true);
      tablet = await world.addDevice('Tablet', direct: true);
    });

    List<DirectRoute> routes(TestDevice from, TestDevice to) =>
        from.direct.reachability.routes()[to.id] ?? <DirectRoute>[];

    Future<Uint8List> presenceOf(
      TestDevice device, {
      TestDevice? signer,
      int? port,
      List<String> ips = const <String>['127.0.0.1'],
      DateTime? updatedAt,
    }) => sealSigned(
      key: device.identity.keys.meta,
      aad: Aad.presence(device.id),
      body: Presence(
        deviceId: device.id,
        port: port ?? device.port,
        addrs: <PresenceAddress>[
          for (final String ip in ips) PresenceAddress(ip: ip, kind: AddressKind.lan),
        ],
        updatedAt: updatedAt ?? world.clock(),
      ).toJson(),
      signer: (signer ?? device).identity.keyPair,
    );

    test(
      'bekannte Adresse: `hello` beweist das Gerät → erreichbar, Adresse und Port gemerkt',
      () async {
        await phone.learn(mac);
        expect(routes(phone, mac), <DirectRoute>[
          DirectRoute(ip: '127.0.0.1', port: mac.port, kind: AddressKind.lan),
        ]);
        final DeviceAddresses known = (await phone.direct.discovery.known()).of(mac.id);
        expect(known.lan, <String>['127.0.0.1']);
        expect(known.port, mac.port);
      },
    );

    test('unter der bekannten Adresse antwortet ein anderes Gerät → nicht erreichbar', () async {
      // Das Tablet sitzt dort, wo das Handy den Mac vermutet.
      await phone.learn(mac, port: tablet.port);
      expect(routes(phone, mac), isEmpty);
      expect(phone.direct.reachability.checks(mac.id).single.ok, isFalse);
      expect((await phone.direct.discovery.known()).of(mac.id).lan, isEmpty);
    });

    test('Gerät aus → nicht erreichbar; wieder an → beim nächsten Prüfen erreichbar', () async {
      final int port = mac.port;
      await mac.stopServer();
      await phone.learn(mac, port: port);
      expect(routes(phone, mac), isEmpty);
      await mac.startServer();
      await phone.learn(mac);
      expect(routes(phone, mac), hasLength(1));
    });

    test(
      'Bescheid sagen: wer angesprochen wird, prüft selbst nach und kennt dann den Weg',
      () async {
        await phone.learn(mac);
        await mac.direct.discovery.settled();
        expect(routes(mac, phone).single.port, phone.port);
        expect((await mac.direct.discovery.known()).of(phone.id).port, phone.port);
      },
    );

    test('Bescheid sagen mit neuem Port derselben Adresse: wird sofort nachgeprüft', () async {
      // Zweites Profil auf demselben Handy: gleiche Adresse, nach Neustart der App anderer Port.
      await phone.learn(mac);
      await mac.direct.discovery.settled();
      final int old = phone.port;
      await phone.stopServer();
      await phone.startServer();
      expect(phone.port, isNot(old));

      await phone.learn(mac);
      await mac.direct.discovery.settled();
      expect(routes(mac, phone).single.port, phone.port);
    });

    Future<Peer> peerOf(TestDevice at, TestDevice d) async => (await at.peers.find(d.id, null))!;

    test('Bescheid sagen mit falschem Port wird nicht geglaubt', () async {
      // Das Handy behauptet, unter dem Port des Tablets erreichbar zu sein.
      mac.direct.discovery.onHello(
        await peerOf(mac, phone),
        InternetAddress.loopbackIPv4,
        tablet.port,
      );
      await mac.direct.discovery.settled();
      expect(mac.direct.reachability.checks(phone.id).single.ok, isFalse);
      expect(routes(mac, phone), isEmpty);
      expect((await mac.direct.discovery.known()).of(phone.id).lan, isEmpty);
    });

    test(
      'Bescheid sagen von einer nicht erlaubten Adresse oder ohne Port: nichts passiert',
      () async {
        mac.direct.discovery.onHello(
          await peerOf(mac, phone),
          InternetAddress('8.8.8.8'),
          phone.port,
        );
        mac.direct.discovery.onHello(await peerOf(mac, phone), InternetAddress.loopbackIPv4, null);
        await mac.direct.discovery.settled();
        expect(mac.direct.reachability.checks(phone.id), isEmpty);
      },
    );

    test(
      'Adressbuch: eigene Adressen hinterlegen, die anderen lesen und per `hello` prüfen',
      () async {
        await phone.direct.discovery.syncAddressBook();
        expect(world.fake.exists(ServerPaths.presenceFile(phone.id)), isTrue);
        await mac.direct.discovery.syncAddressBook();
        expect(routes(mac, phone).single.port, phone.port);
      },
    );

    test('Adressbuch: der Server sieht weder Adresse noch Port im Klartext', () async {
      await phone.direct.discovery.syncAddressBook();
      final String stored = String.fromCharCodes(
        world.fake.file(ServerPaths.presenceFile(phone.id))!,
      );
      expect(stored, isNot(contains('127.0.0.1')));
      expect(stored, isNot(contains('${phone.port}')));
    });

    test(
      'Adressbuch: unverändert → nicht erneut schreiben; geändert → frühestens nach 5 min',
      () async {
        await phone.direct.discovery.syncAddressBook();
        world.advance(const Duration(minutes: 6));
        await phone.direct.discovery.syncAddressBook();
        expect(world.fake.count('PUT', 'presence/'), 1);
        // Neuer Port = geänderter Eintrag.
        await phone.stopServer();
        await phone.startServer();
        world.advance(const Duration(minutes: 1));
        await phone.direct.discovery.syncAddressBook();
        world.advance(const Duration(minutes: 3));
        await phone.direct.discovery.syncAddressBook();
        expect(world.fake.count('PUT', 'presence/'), 2);
        world.advance(const Duration(minutes: 1));
        await phone.direct.discovery.syncAddressBook();
        expect(world.fake.count('PUT', 'presence/'), 2);
      },
    );

    test('Adressbuch: ohne laufenden Empfang wird nichts hinterlegt', () async {
      await phone.stopServer();
      await phone.direct.discovery.syncAddressBook();
      expect(world.fake.count('PUT', 'presence/'), 0);
    });

    test(
      'Adressbuch: gelesen wird höchstens alle 30 s; Unverändertes wird nicht geladen',
      () async {
        await phone.direct.discovery.syncAddressBook();
        final int before = world.fake.count('PROPFIND', 'presence');
        await mac.direct.discovery.syncAddressBook();
        await mac.direct.discovery.syncAddressBook();
        expect(world.fake.count('PROPFIND', 'presence') - before, 1);
        world.advance(const Duration(seconds: 31));
        await mac.direct.discovery.syncAddressBook();
        expect(world.fake.count('PROPFIND', 'presence') - before, 2);
        expect(world.fake.count('GET', ServerPaths.presenceFile(phone.id)), 1);
      },
    );

    test(
      'Adressbuch: Eintrag, den ein anderes Gruppenmitglied unterschrieb, wird verworfen',
      () async {
        // Das Tablet will Sendungen an das Handy zu sich umleiten.
        world.fake.plant(
          ServerPaths.presenceFile(phone.id),
          await presenceOf(phone, signer: tablet, port: tablet.port),
        );
        await mac.direct.discovery.syncAddressBook();
        expect((await mac.direct.discovery.known()).of(phone.id).port, isNull);
        expect(mac.direct.reachability.checks(phone.id), isEmpty);
      },
    );

    test('Adressbuch: Eintrag eines Geräts unter dem Namen eines anderen wird verworfen', () async {
      world.fake.plant(ServerPaths.presenceFile(phone.id), await presenceOf(tablet));
      await mac.direct.discovery.syncAddressBook();
      expect((await mac.direct.discovery.known()).of(phone.id).port, isNull);
    });

    test('Adressbuch: Datenmüll und Einträge fremder Geräte stören nicht', () async {
      world.fake.plant(ServerPaths.presenceFile(phone.id), <int>[1, 2, 3]);
      world.fake.plant(ServerPaths.presenceFile('f' * 32), <int>[1, 2, 3]);
      world.fake.plant('${ServerPaths.presenceDir}/quatsch.txt', <int>[1, 2, 3]);
      await mac.direct.discovery.syncAddressBook();
      expect((await mac.direct.discovery.known()).devices, isEmpty);
    });

    test('Adressbuch: ein älterer, echter Eintrag ersetzt den neueren nicht', () async {
      final DateTime start = world.clock();
      world.fake.plant(ServerPaths.presenceFile(phone.id), await presenceOf(phone));
      await mac.direct.discovery.syncAddressBook();
      world.advance(const Duration(seconds: 31));
      world.fake.plant(
        ServerPaths.presenceFile(phone.id),
        await presenceOf(phone, port: 1234, updatedAt: start.subtract(const Duration(hours: 1))),
      );
      await mac.direct.discovery.syncAddressBook();
      expect((await mac.direct.discovery.known()).of(phone.id).port, phone.port);
    });

    test('Adressbuch: öffentliche Adressen im Eintrag werden nie angesprochen', () async {
      world.fake.plant(
        ServerPaths.presenceFile(phone.id),
        await presenceOf(phone, ips: <String>['8.8.8.8', '127.0.0.1']),
      );
      await mac.direct.discovery.syncAddressBook();
      expect((await mac.direct.discovery.known()).of(phone.id).lan, <String>['127.0.0.1']);
      expect(mac.direct.reachability.checks(phone.id).map((AddressCheck c) => c.route.ip), <String>[
        '127.0.0.1',
      ]);
    });

    test('Adressbuch: WebDAV nicht erreichbar ist kein Fehler', () async {
      world.fake.failWhen((String method, String path) => true, times: 100);
      await phone.direct.discovery.syncAddressBook();
      await phone.learn(mac);
      expect(routes(phone, mac), hasLength(1));
    });

    test('ein Weg auf Knopfdruck: geprüft wird nur dieser Weg zu diesem Gerät', () async {
      await phone.learn(mac);
      world.advance(config.reachableMaxAge + const Duration(seconds: 1));
      expect(routes(phone, mac), isEmpty);
      expect(await phone.direct.discovery.checkWay(mac.id, AddressKind.lan), isTrue);
      expect(routes(phone, mac), hasLength(1));
      expect(routes(phone, tablet), isEmpty);
      expect(await phone.direct.discovery.checkWay(mac.id, AddressKind.tailnet), isFalse);
      expect(
        (await phone.direct.discovery.known()).of(mac.id).confirmedAt['127.0.0.1'],
        world.clock(),
      );
    });

    test('feste Adressen: nur private IPv4-Adressen lassen sich eintragen', () async {
      for (final String bad in <String>['8.8.8.8', 'mac.local', 'fd00::1']) {
        await expectLater(
          () => phone.direct.discovery.setFixedAddresses(mac.id, <String>[bad]),
          throwsFormatException,
        );
      }
      await phone.direct.discovery.setFixedAddresses(mac.id, <String>['192.168.1.20']);
      expect((await phone.direct.discovery.known()).of(mac.id).fixed, <String>['192.168.1.20']);
    });

    test(
      'Scan: Gerät unter neuer Adresse im selben /24-Netz wird gefunden; danach 1 min Ruhe',
      () async {
        // Der Mac „zieht um" auf 127.0.0.5; das Handy kennt nur noch seinen Port.
        await mac.stopServer();
        await mac.startServer(bind: const <String>['127.0.0.5']);
        await tablet.stopServer();
        await phone.store.saveAddresses(
          KnownAddresses.empty
              .withDevice(
                mac.id,
                DeviceAddresses(
                  port: mac.port,
                  fixed: const <String>[],
                  tailnet: null,
                  lan: const <String>[],
                  presenceAt: null,
                  confirmedAt: <String, DateTime>{},
                ),
              )
              .toJson(),
        );
        await phone.direct.discovery.scan();
        expect(routes(phone, mac), <DirectRoute>[
          DirectRoute(ip: '127.0.0.5', port: mac.port, kind: AddressKind.lan),
        ]);
        expect((await phone.direct.discovery.known()).of(mac.id).lan, <String>['127.0.0.5']);

        // Das Tablet fehlt noch, aber der nächste Scan startet erst nach der Pause.
        await tablet.startServer(bind: const <String>['127.0.0.9']);
        await phone.store.saveAddresses(
          (await phone.direct.discovery.known())
              .withDevice(
                tablet.id,
                DeviceAddresses(
                  port: tablet.port,
                  fixed: const <String>[],
                  tailnet: null,
                  lan: const <String>[],
                  presenceAt: null,
                  confirmedAt: <String, DateTime>{},
                ),
              )
              .toJson(),
        );
        await phone.direct.discovery.scan();
        expect(routes(phone, tablet), isEmpty);
        world.advance(config.scanMinInterval);
        await phone.direct.discovery.scan();
        expect(routes(phone, tablet).single.ip, '127.0.0.9');
      },
      // WHY: 127.0.0.5 ist nur unter Linux ohne Einrichtung eine eigene Adresse.
      skip: Platform.isLinux ? false : 'braucht weitere Loopback-Adressen (nur Linux)',
    );

    test(
      'Bereich `a.b.c.*`: findet genau dieses Gerät und merkt die Adresse; sonst „nicht gefunden"',
      () async {
        await mac.stopServer();
        await mac.startServer(bind: const <String>['127.0.0.7']);
        await phone.store.saveAddresses(
          KnownAddresses.empty
              .withDevice(
                mac.id,
                DeviceAddresses.none.withVerified(
                  DirectRoute(ip: '127.0.0.3', port: mac.port, kind: AddressKind.lan),
                  world.clock(),
                ),
              )
              .toJson(),
        );
        const AddressRange range = AddressRange('127.0.0');
        expect(await phone.direct.discovery.searchRange(mac.id, range), '127.0.0.7');
        expect((await phone.direct.discovery.known()).of(mac.id).lan.first, '127.0.0.7');
        await tablet.stopServer();
        expect(await phone.direct.discovery.searchRange(tablet.id, range), isNull);
      },
      skip: Platform.isLinux ? false : 'braucht weitere Loopback-Adressen (nur Linux)',
    );
  });
}
