// WHAT: WebDAV-Client: dieselben Vertrags-Tests gegen den Test-Nachbau UND gegen wsgidav.
// WHY: doppelt: nur so ist belegt, dass der Nachbau (auf dem die Sync-Tests laufen) sich für unsere sechs Aufrufe wie ein echter Server verhält.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/webdav/client.dart';

import '../support/fake_webdav.dart';
import '../support/real_webdav.dart';

typedef ServerHandle = ({Uri baseUrl, Future<void> Function() close});

void contractTests(String label, Future<ServerHandle> Function() start, {String? skip}) {
  group('Vertrag gegen $label', skip: skip, () {
    late ServerHandle server;
    late WebDavClient dav;

    setUpAll(() async {
      server = await start();
      dav = WebDavClient(baseUrl: server.baseUrl, user: 'user', password: 'pass');
    });

    tearDownAll(() async {
      dav.close();
      await server.close();
    });

    test('MKCOL: neu → true, vorhanden → false, Elternordner fehlt → 409', () async {
      expect(await dav.mkcol('mk'), isTrue);
      expect(await dav.mkcol('mk'), isFalse);
      await expectLater(
        dav.mkcol('fehlt/unter'),
        throwsA(
          isA<WebDavStatusException>().having((WebDavStatusException e) => e.status, 'status', 409),
        ),
      );
    });

    test('PUT/GET: Rundlauf, 404 → null, Größengrenze', () async {
      await dav.mkcol('pg');
      final Uint8List data = randomBytes(5000);
      await dav.put('pg/a.bin', data);
      expect(await dav.get('pg/a.bin', maxBytes: 5000), data);
      expect(await dav.get('pg/fehlt.bin', maxBytes: 10), isNull);
      await expectLater(
        dav.get('pg/a.bin', maxBytes: 4999),
        throwsA(isA<WebDavProtocolException>()),
      );
      await dav.put('pg/a.bin', utf8Bytes('neu'));
      expect(await dav.get('pg/a.bin', maxBytes: 10), utf8Bytes('neu'));
    });

    test('PROPFIND: Kinder mit Name, Größe, Zeit; Ordner selbst getrennt', () async {
      await dav.mkcol('ls');
      await dav.mkcol('ls/unter');
      await dav.put('ls/chunk-00000.bin', Uint8List(7));
      await dav.put('ls/manifest.bin', Uint8List(3));
      final DavListing listing = (await dav.list('ls'))!;
      expect(listing.self?.isCollection, isTrue);
      expect(listing.self?.name, 'ls');
      final Map<String, DavEntry> byName = <String, DavEntry>{
        for (final DavEntry e in listing.children) e.name: e,
      };
      expect(byName.keys.toSet(), <String>{'unter', 'chunk-00000.bin', 'manifest.bin'});
      expect(byName['unter']!.isCollection, isTrue);
      expect(byName['chunk-00000.bin']!.size, 7);
      expect(byName['chunk-00000.bin']!.isCollection, isFalse);
      expect(byName['manifest.bin']!.modified, isNotNull);
      expect(byName['manifest.bin']!.etag, isNotNull);
      expect(listing.serverTime.isUtc, isTrue);
      expect(
        listing.serverTime.difference(byName['manifest.bin']!.modified!).abs(),
        lessThan(const Duration(minutes: 1)),
      );
      expect(await dav.list('gibt-es-nicht'), isNull);
    });

    test('putIfAbsent: legt nur an, überschreibt nie', () async {
      await dav.mkcol('ia');
      expect(await dav.putIfAbsent('ia/group.json', utf8Bytes('eins')), isTrue);
      expect(await dav.putIfAbsent('ia/group.json', utf8Bytes('zwei')), isFalse);
      expect(await dav.get('ia/group.json', maxBytes: 10), utf8Bytes('eins'));
    });

    test('MOVE: tmp → Ziel, Quelle weg, vorhandenes Ziel wird ersetzt', () async {
      await dav.mkcol('mv');
      await dav.put('mv/manifest.tmp', utf8Bytes('m1'));
      await dav.move('mv/manifest.tmp', 'mv/manifest.bin');
      expect(await dav.get('mv/manifest.tmp', maxBytes: 10), isNull);
      expect(await dav.get('mv/manifest.bin', maxBytes: 10), utf8Bytes('m1'));
      await dav.put('mv/manifest.tmp', utf8Bytes('m2'));
      await dav.move('mv/manifest.tmp', 'mv/manifest.bin');
      expect(await dav.get('mv/manifest.bin', maxBytes: 10), utf8Bytes('m2'));
    });

    test('DELETE: Datei und Ordner, beides wiederholbar', () async {
      await dav.mkcol('rm');
      await dav.put('rm/a.bin', Uint8List(1));
      await dav.deleteFile('rm/a.bin');
      await dav.deleteFile('rm/a.bin');
      await dav.put('rm/b.bin', Uint8List(1));
      await dav.deleteDir('rm');
      await dav.deleteDir('rm');
      expect(await dav.list('rm'), isNull);
    });

    test('falsches Passwort → WebDavAuthException', () async {
      final WebDavClient wrong = WebDavClient(
        baseUrl: server.baseUrl,
        user: 'user',
        password: 'falsch',
      );
      addTearDown(wrong.close);
      await expectLater(wrong.list(''), throwsA(isA<WebDavAuthException>()));
      await expectLater(wrong.put('x.bin', Uint8List(1)), throwsA(isA<WebDavAuthException>()));
    });
  });
}

Future<void> main() async {
  contractTests('Test-Nachbau', () async {
    final FakeWebDav fake = await FakeWebDav.start();
    return (baseUrl: fake.baseUrl, close: fake.close);
  });

  final String? wsgidav = await RealWebDav.findExecutable();
  contractTests(
    'wsgidav (echter Server)',
    skip: wsgidav == null ? 'wsgidav nicht installiert (pip install wsgidav cheroot)' : null,
    () async {
      final RealWebDav real = await RealWebDav.start();
      return (baseUrl: real.baseUrl, close: real.close);
    },
  );

  group('Fehlerbilder', () {
    late FakeWebDav fake;
    late WebDavClient dav;

    setUp(() async {
      fake = await FakeWebDav.start();
      dav = WebDavClient(baseUrl: fake.baseUrl, user: 'user', password: 'pass');
    });

    tearDown(() async {
      dav.close();
      await fake.close();
    });

    test('Verbindung bricht ab → WebDavNetworkException', () async {
      fake.failWhen((String m, String p) => m == 'PUT', status: 0);
      await expectLater(dav.put('a.bin', Uint8List(1)), throwsA(isA<WebDavNetworkException>()));
    });

    test('Server nicht erreichbar → WebDavNetworkException', () async {
      await fake.close();
      await expectLater(dav.list(''), throwsA(isA<WebDavNetworkException>()));
    });

    test('5xx → WebDavStatusException mit isServerFault', () async {
      fake.failWhen((String m, String p) => true, status: 503);
      await expectLater(
        dav.list(''),
        throwsA(
          isA<WebDavStatusException>().having(
            (WebDavStatusException e) => e.isServerFault,
            'isServerFault',
            isTrue,
          ),
        ),
      );
    });

    test('Basis-URL mit Unterordner wird vorangestellt', () async {
      fake.plant('/konto/files/a.bin', <int>[1, 2]);
      final WebDavClient sub = WebDavClient(
        baseUrl: fake.baseUrl.replace(path: '/konto/files/'),
        user: 'user',
        password: 'pass',
      );
      addTearDown(sub.close);
      expect(await sub.get('a.bin', maxBytes: 10), <int>[1, 2]);
      expect((await sub.list(''))!.children.single.name, 'a.bin');
    });

    test('kein Klartext-HTTP außerhalb des eigenen Rechners', () {
      expect(
        () => WebDavClient(baseUrl: Uri.parse('http://example.com/'), user: 'u', password: 'p'),
        throwsArgumentError,
      );
    });
  });
}
