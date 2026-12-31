// WHAT: Link für andere: Hochladen, Lesen mit dem Schlüssel aus dem Link, Widerruf, tägliche Pflege.  Server = FakeWebDav (echtes HTTP); die öffentliche Website liest dieselben Dateien (MockClient).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/publiclink/link_payload.dart';
import 'package:simpleshare/core/publiclink/link_publisher.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';
import 'package:simpleshare/core/webdav/client.dart';

import '../../support/fake_webdav.dart';

const String _uploadDir = 'publicsharing';
final Uri _publicBase = Uri.parse('https://share.example.org/');
final Uint8List _page = utf8Bytes('<!doctype html><p>Seite</p>');

class _Setup {
  _Setup(this.dav, this.owner, this.keyPair, this.dir);

  final FakeWebDav dav;
  final LinkOwner owner;
  final DeviceKeyPair keyPair;
  final Directory dir;

  /// Was die öffentliche Website liefert; `null` = Datei aus dem Upload-Ordner.
  Uint8List? Function(String path)? override;

  /// So viele öffentliche Abrufe scheitern noch: mit [failAsNoAnswer] ohne Antwort, sonst 404.
  int failNext = 0;
  bool failAsNoAnswer = false;
  int publicFetches = 0;

  LinkPublisher publisher({bool trusted = true, Uint8List? page, Uri? publicBase}) => LinkPublisher(
    upload: WebDavClient(
      baseUrl: dav.baseUrl.resolve('$_uploadDir/'),
      user: dav.user,
      password: dav.password,
    ),
    group: WebDavClient(baseUrl: dav.baseUrl, user: dav.user, password: dav.password),
    publicBase: publicBase ?? _publicBase,
    owner: owner,
    page: page ?? _page,
    publicKeyOf: (String id) => trusted && id == owner.deviceId ? keyPair.publicKey : null,
    probeRetryDelays: const <Duration>[Duration.zero, Duration.zero],
    publicHttp: MockClient((http.Request request) async {
      publicFetches++;
      if (failNext > 0) {
        failNext--;
        if (failAsNoAnswer) {
          throw http.ClientException('keine Antwort');
        }
        return http.Response('', 404);
      }
      final String path = request.url.path.replaceFirst(RegExp('/\$'), '/index.html');
      final Uint8List? bytes = override?.call(path) ?? dav.file('/$_uploadDir$path');
      return bytes == null ? http.Response('', 404) : http.Response.bytes(bytes, 200);
    }),
  );

  Future<LinkPayload> payload(List<int> bytes) async {
    final File f = await File(p.join(dir.path, 'daten.bin')).writeAsBytes(bytes);
    return prepareLinkPayload(
      LinkFiles(<LinkSource>[LinkSource(path: f.path, name: 'daten.bin')]),
      dir,
      DateTime.utc(2026),
    );
  }
}

Future<_Setup> _setup() async {
  final FakeWebDav dav = await FakeWebDav.start();
  dav.plant('/$_uploadDir/.keep', <int>[]);
  dav.plant('/${ServerPaths.root}/.keep', <int>[]);
  final DeviceKeyPair keyPair = await DeviceKeyPair.generate();
  final _Setup s = _Setup(
    dav,
    LinkOwner(deviceId: randomId(), metaKey: randomBytes(32), signer: keyPair),
    keyPair,
    await Directory.systemTemp.createTemp('link_test'),
  );
  addTearDown(() async {
    await dav.close();
    await s.dir.delete(recursive: true);
  });
  return s;
}

/// Liest einen Link so, wie die Entschlüsselungsseite es tut: nur mit dem Text des Links.
/// [data]: Inhalt je Datei in der Reihenfolge des Kopfs.
Future<({LinkHead head, List<Uint8List> data})> _readAsRecipient(
  FakeWebDav dav,
  String link,
) async {
  final Uri uri = Uri.parse(link);
  final Uint8List key = base64Url.decode(base64Url.normalize(uri.fragment));
  final String linkId = uri.pathSegments.where((String s) => s.isNotEmpty).last;
  final LinkKeys keys = await LinkKeys.derive(key);
  final LinkHead head = await openLinkHead(
    keys,
    linkId,
    dav.file('/$_uploadDir/${LinkPaths.head(linkId)}')!,
  );
  final List<BytesBuilder> data = <BytesBuilder>[for (final _ in head.files) BytesBuilder()];
  for (final LinkChunk c in head.chunks) {
    final Uint8List plain = await openLinkChunk(
      keys,
      linkId,
      c.index,
      isLast: c.isLastOfFile,
      sealed: dav.file('/$_uploadDir/${LinkPaths.chunk(linkId, c.index)}')!,
    );
    expect(plain.length, c.length);
    data[c.file].add(plain);
  }
  return (head: head, data: <Uint8List>[for (final BytesBuilder b in data) b.takeBytes()]);
}

void main() {
  test('Hochladen in Stücken: Empfänger liest mit dem Link allein die gleiche Datei', () async {
    final _Setup s = await _setup();
    final Uint8List original = randomBytes(config.chunkBytes + 1000);
    final LinkPublisher pub = s.publisher();
    final List<int> progress = <int>[];
    final LinkRecord record = await pub.publish(
      await s.payload(original),
      ttlDays: 7,
      progress: (int done, int total) => progress.add(done),
    );

    expect(progress, <int>[1, 2]);
    expect(record.link, startsWith('https://share.example.org/s/${record.linkId}/#'));
    expect(record.expiresAt.difference(record.createdAt), const Duration(days: 7));
    expect(s.dav.pathsUnder('/$_uploadDir/s/${record.linkId}').map(p.posix.basename), <String>[
      'chunk-00000.bin',
      'chunk-00001.bin',
      'head.bin',
      'index.html',
    ]);
    expect(s.dav.file('/$_uploadDir/s/${record.linkId}/index.html'), _page);
    expect(s.dav.exists('/$_uploadDir/index.html'), isTrue);
    expect(s.dav.exists('/$_uploadDir/s/index.html'), isTrue);

    final ({LinkHead head, List<Uint8List> data}) got = await _readAsRecipient(s.dav, record.link);
    expect(got.data.single, original);
    expect(got.head.files.single.name, 'daten.bin');
    expect(got.head.kind, LinkKind.file);

    final List<LinkRecord> listed = await pub.records();
    expect(listed.single.link, record.link);
  });

  test('Mehrere Dateien: einzeln lesbar, Eintrag „erste +N“ mit Summe', () async {
    final _Setup s = await _setup();
    final List<Uint8List> originals = <Uint8List>[
      randomBytes(config.chunkBytes + 7),
      Uint8List(0),
      randomBytes(300),
    ];
    final List<LinkSource> sources = <LinkSource>[
      for (final (int i, Uint8List bytes) in originals.indexed)
        LinkSource(
          path: (await File(p.join(s.dir.path, 'f$i')).writeAsBytes(bytes)).path,
          name: 'bild.jpg',
          mime: 'image/jpeg',
        ),
    ];
    final List<int> progress = <int>[];
    final LinkRecord record = await s.publisher().publish(
      await prepareLinkPayload(LinkFiles(sources), s.dir, DateTime.utc(2026)),
      ttlDays: 7,
      progress: (int done, int total) => progress.add(done * 10 + total),
    );
    expect(progress, <int>[14, 24, 34, 44]);
    expect(record.name, 'bild.jpg +2');
    expect(record.size, config.chunkBytes + 307);
    expect(record.kind, LinkKind.file);

    final ({LinkHead head, List<Uint8List> data}) got = await _readAsRecipient(s.dav, record.link);
    expect(got.data, originals);
    expect(got.head.files.map((LinkFile f) => f.name), <String>[
      'bild.jpg',
      'bild (2).jpg',
      'bild (3).jpg',
    ]);
    expect(got.head.files.map((LinkFile f) => f.mime).toSet(), <String>{'image/jpeg'});
  });

  test('Datei ändert sich vor dem Hochladen → Abbruch ohne halben Link', () async {
    final _Setup s = await _setup();
    final File a = await File(p.join(s.dir.path, 'a')).writeAsBytes(<int>[1, 2]);
    final File b = await File(p.join(s.dir.path, 'b')).writeAsBytes(<int>[3]);
    final LinkPayload payload = await prepareLinkPayload(
      LinkFiles(<LinkSource>[
        LinkSource(path: a.path, name: 'a'),
        LinkSource(path: b.path, name: 'b'),
      ]),
      s.dir,
      DateTime.utc(2026),
    );
    await b.writeAsBytes(<int>[3, 4]);
    await expectLater(
      s.publisher().publish(payload, ttlDays: 1),
      throwsA(isA<FileSystemException>()),
    );
    expect(s.dav.pathsUnder('/${ServerPaths.linksDir}'), isEmpty);
    expect(
      s.dav.pathsUnder('/$_uploadDir/s').where((String x) => !x.endsWith('/s/index.html')),
      isEmpty,
    );
  });

  test('Datei wächst während des Hochladens → Abbruch ohne halben Link', () async {
    final _Setup s = await _setup();
    final File a = await File(p.join(s.dir.path, 'a'))
        .writeAsBytes(randomBytes(config.chunkBytes + 3));
    final LinkPayload payload = await prepareLinkPayload(
      LinkFiles(<LinkSource>[LinkSource(path: a.path, name: 'a')]),
      s.dir,
      DateTime.utc(2026),
    );
    s.dav.beforeReply = (String method, String path) async {
      if (method == 'PUT' && path.endsWith('chunk-00000.bin')) {
        await a.writeAsBytes(<int>[9], mode: FileMode.append);
      }
    };
    await expectLater(
      s.publisher().publish(payload, ttlDays: 1),
      throwsA(isA<FileSystemException>()),
    );
    s.dav.beforeReply = null;
    expect(s.dav.pathsUnder('/${ServerPaths.linksDir}'), isEmpty);
  });

  test('Server sieht weder Namen noch Schlüssel', () async {
    final _Setup s = await _setup();
    final LinkRecord record = await s.publisher().publish(
      await s.payload(utf8.encode('geheim')),
      ttlDays: 1,
    );
    final String keyText = Uri.parse(record.link).fragment;
    for (final String path in s.dav.pathsUnder('/')) {
      final Uint8List? bytes = s.dav.file(path);
      if (bytes == null) {
        continue;
      }
      final String asText = latin1.decode(bytes);
      expect(asText, isNot(contains('daten.bin')), reason: path);
      expect(asText, isNot(contains(keyText)), reason: path);
      expect(asText, isNot(contains('geheim')), reason: path);
    }
  });

  test('anderer Schlüssel oder vertauschte Chunks → nicht lesbar', () async {
    final _Setup s = await _setup();
    final LinkRecord record = await s.publisher().publish(
      await s.payload(randomBytes(config.chunkBytes + 1)),
      ttlDays: 1,
    );
    final LinkKeys wrong = await LinkKeys.derive(randomBytes(32));
    final Uint8List head = s.dav.file('/$_uploadDir/${LinkPaths.head(record.linkId)}')!;
    expect(() => openLinkHead(wrong, record.linkId, head), throwsA(isA<CodecException>()));

    final LinkKeys keys = await LinkKeys.derive(record.key);
    final Uint8List first = s.dav.file('/$_uploadDir/${LinkPaths.chunk(record.linkId, 0)}')!;
    // Erster Chunk als letzter ausgegeben (abgeschnitten) bzw. unter anderer Nummer.
    expect(
      () => openLinkChunk(keys, record.linkId, 0, isLast: true, sealed: first),
      throwsA(isA<AeadException>()),
    );
    expect(
      () => openLinkChunk(keys, record.linkId, 1, isLast: true, sealed: first),
      throwsA(isA<AeadException>()),
    );
    // Kopf eines anderen Links unter dieser ID.
    expect(() => openLinkHead(keys, randomId(), head), throwsA(isA<CodecException>()));
  });

  test('Abbruch beim Hochladen: kein halber Link, kein Eintrag', () async {
    final _Setup s = await _setup();
    s.dav.failWhen((String method, String path) => method == 'PUT' && path.contains('chunk-'));
    await expectLater(
      s.publisher().publish(await s.payload(randomBytes(10)), ttlDays: 1),
      throwsA(isA<WebDavException>()),
    );
    expect(s.dav.pathsUnder('/${ServerPaths.linksDir}'), isEmpty);
    expect(
      s.dav.pathsUnder('/$_uploadDir/s').where((String x) => !x.endsWith('index.html')),
      isEmpty,
    );
    expect(await s.publisher().records(), isEmpty);
  });

  test('Widerruf löscht Daten und Eintrag', () async {
    final _Setup s = await _setup();
    final LinkPublisher pub = s.publisher();
    final LinkRecord record = await pub.publish(await s.payload(<int>[1, 2, 3]), ttlDays: 1);
    await pub.revoke(record);
    expect(s.dav.exists('/$_uploadDir/s/${record.linkId}'), isFalse);
    expect(await pub.records(), isEmpty);
  });

  test(
    'Widerruf unter anderer öffentlicher Adresse: abgelehnt, Daten und Eintrag bleiben (M2)',
    () async {
      final _Setup s = await _setup();
      final LinkRecord record = await s.publisher().publish(await s.payload(<int>[1]), ttlDays: 1);
      final LinkPublisher other = s.publisher(publicBase: Uri.parse('https://anders.example.org/'));
      await expectLater(other.revoke(record), throwsA(isA<LinkElsewhereException>()));
      expect(s.dav.exists('/$_uploadDir/s/${record.linkId}'), isTrue);
      expect(await other.records(), hasLength(1));

      // Pflege lässt fremde Links in Ruhe, auch abgelaufene.
      s.dav.advance(const Duration(days: 2));
      expect((await other.maintain()).expired, 0);
      expect(await other.records(), hasLength(1));
    },
  );

  test('Neue App-Version mit anderer Seite widerruft alte Links nicht (M1)', () async {
    final _Setup s = await _setup();
    await s.publisher().publish(await s.payload(<int>[1]), ttlDays: 7);
    final LinkPublisher updated = s.publisher(page: utf8Bytes('<!doctype html><p>neu</p>'));
    expect((await updated.maintain()).tampered, isEmpty);
    expect(await updated.records(), hasLength(1));
  });

  test(
    'Seite auf dem Server verändert, Website zeigt der App das Original: erkannt (L3)',
    () async {
      final _Setup s = await _setup();
      final LinkPublisher pub = s.publisher();
      final LinkRecord record = await pub.publish(await s.payload(<int>[1]), ttlDays: 7);
      final String pagePath = '/${LinkPaths.page(record.linkId)}';
      s.dav.plant('/$_uploadDir$pagePath', utf8.encode('<script>böse'));
      s.override = (String path) => path == pagePath ? _page : null;
      expect((await pub.maintain()).tampered.single.linkId, record.linkId);
    },
  );

  test('Eintrag eines nicht vertrauten Geräts wird übergangen', () async {
    final _Setup s = await _setup();
    await s.publisher().publish(await s.payload(<int>[1]), ttlDays: 1);
    expect(await s.publisher(trusted: false).records(), isEmpty);
  });

  test('Pflege: abgelaufen, Seite verändert, verwaiste Ordner', () async {
    final _Setup s = await _setup();
    final LinkPublisher pub = s.publisher();
    final LinkRecord short = await pub.publish(await s.payload(<int>[1]), ttlDays: 1);
    final LinkRecord long = await pub.publish(await s.payload(<int>[2]), ttlDays: 30);
    final LinkRecord changed = await pub.publish(await s.payload(<int>[3]), ttlDays: 30);
    s.dav.plant('/$_uploadDir/${LinkPaths.page(changed.linkId)}', utf8.encode('<script>böse'));
    // Halber Link mit Marke (abgebrochenes Hochladen) bzw. Ordner ohne Marke (andere Gruppe).
    final String oldOrphan = randomId();
    s.dav.plant('/$_uploadDir/s/$oldOrphan/chunk-00000.bin', <int>[0]);
    s.dav.plant('/${ServerPaths.linkPendingFile(oldOrphan)}', <int>[]);
    final String foreign = randomId();
    s.dav.plant('/$_uploadDir/s/$foreign/chunk-00000.bin', <int>[0]);

    s.dav.advance(const Duration(days: 1, hours: 1));
    final String freshOrphan = randomId();
    s.dav.plant('/$_uploadDir/s/$freshOrphan/chunk-00000.bin', <int>[0]);
    s.dav.plant('/${ServerPaths.linkPendingFile(freshOrphan)}', <int>[]);

    final LinkMaintenance result = await pub.maintain();
    expect(result.expired, 1);
    expect(result.tampered.map((LinkRecord r) => r.linkId), <String>[changed.linkId]);
    expect(result.orphans, 1);
    expect((await pub.records()).map((LinkRecord r) => r.linkId), <String>[long.linkId]);
    expect(s.dav.exists('/$_uploadDir/s/${short.linkId}'), isFalse);
    expect(s.dav.exists('/$_uploadDir/s/${changed.linkId}'), isFalse);
    expect(s.dav.exists('/$_uploadDir/s/$oldOrphan'), isFalse);
    expect(s.dav.exists('/${ServerPaths.linkPendingFile(oldOrphan)}'), isFalse);
    expect(s.dav.exists('/$_uploadDir/s/$freshOrphan'), isTrue);
    expect(s.dav.exists('/$_uploadDir/s/$foreign'), isTrue);
    // Nach erfolgreichem Hochladen bleibt keine Marke.
    expect(s.dav.exists('/${ServerPaths.linkPendingFile(long.linkId)}'), isFalse);
  });

  test('Pflege: Website nicht erreichbar zählt nicht als verändert', () async {
    final _Setup s = await _setup();
    final LinkPublisher pub = s.publisher();
    await pub.publish(await s.payload(<int>[1]), ttlDays: 7);
    s.override = (String _) => null;
    final LinkMaintenance result = await pub.maintain();
    expect(result.tampered, isEmpty);
    expect(await pub.records(), hasLength(1));
  });

  test('Einrichtungsprüfung', () async {
    final _Setup s = await _setup();
    expect(await s.publisher().probe(), LinkProbe.ok);
    expect(s.dav.pathsUnder('/$_uploadDir').where((String x) => x.contains('probe-')), isEmpty);

    s.override = (String _) => Uint8List.fromList(<int>[1, 2, 3]);
    expect(await s.publisher().probe(), LinkProbe.altered);
    s.override = (String _) => null;
    s.dav.remove('/$_uploadDir');
    expect(await s.publisher().probe(), LinkProbe.uploadFailed);
  });

  group('Einrichtungsprüfung wiederholt Aussetzer', () {
    Iterable<String> probeFiles(_Setup s) =>
        s.dav.pathsUnder('/$_uploadDir').where((String x) => x.contains('probe-'));

    test('zwei Fehlschläge, dann geliefert → ok', () async {
      final _Setup s = await _setup();
      s.failNext = 2;
      expect(await s.publisher().probe(), LinkProbe.ok);
      expect(s.publicFetches, 4); // .bin: 3 Versuche, .html: 1
      expect(probeFiles(s), isEmpty);
    });

    test('dauerhaft 404 → notPublic, Testdatei gelöscht', () async {
      final _Setup s = await _setup();
      s.failNext = 1000;
      expect(await s.publisher().probe(), LinkProbe.notPublic);
      expect(s.publicFetches, 3);
      expect(probeFiles(s), isEmpty);
    });

    test('keine Antwort → unreachable, Testdatei gelöscht', () async {
      final _Setup s = await _setup();
      s.failNext = 1000;
      s.failAsNoAnswer = true;
      expect(await s.publisher().probe(), LinkProbe.unreachable);
      expect(s.publicFetches, 3);
      expect(probeFiles(s), isEmpty);
    });

    test('veränderte Bytes → altered ohne Wiederholung', () async {
      final _Setup s = await _setup();
      s.override = (String _) => Uint8List.fromList(<int>[1, 2, 3]);
      expect(await s.publisher().probe(), LinkProbe.altered);
      expect(s.publicFetches, 1);
    });
  });

  test('Eintrag: Adresse muss https://…/s/<linkId>/ sein (L6)', () {
    final String id = randomId();
    LinkRecord withUrl(String url) => LinkRecord(
      linkId: id,
      key: randomBytes(32),
      pageUrl: Uri.parse(url),
      name: 'a',
      kind: LinkKind.file,
      size: 1,
      createdAt: DateTime.utc(2026),
      expiresAt: DateTime.utc(2026, 2),
      creator: randomId(),
      pageSha256: randomBytes(32),
    );
    expect(withUrl('https://share.example.org/s/$id/').linkId, id);
    for (final String bad in <String>[
      'http://share.example.org/s/$id/',
      'https://share.example.org/s/${randomId()}/',
      'https://share.example.org/s/$id/?x=1',
      'https://u:p@share.example.org/s/$id/',
      'https://share.example.org/x/$id/',
    ]) {
      expect(() => withUrl(bad), throwsFormatException, reason: bad);
    }
  });

  test('öffentliche Adresse wird geprüft', () {
    expect(parsePublicBase('https://share.example.org').toString(), 'https://share.example.org/');
    expect(() => parsePublicBase('http://share.example.org/'), throwsFormatException);
    expect(() => parsePublicBase('https://share.example.org/#x'), throwsFormatException);
    expect(() => parsePublicBase('https://u:p@share.example.org/'), throwsFormatException);
  });

  test('nicht wählbare Gültigkeit → Fehler', () async {
    final _Setup s = await _setup();
    expect(
      () async => s.publisher().publish(await s.payload(<int>[1]), ttlDays: 3),
      throwsArgumentError,
    );
  });
}
