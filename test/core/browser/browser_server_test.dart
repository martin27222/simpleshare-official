// WHAT: Browser-Server (D42): Seite und Link verschlüsselt, Empfang in Reihenfolge, Grenzen, Schließen.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/browser/announcement.dart';
import 'package:simpleshare/core/browser/browser_server.dart';
import 'package:simpleshare/core/browser/browser_wire.dart';
import 'package:simpleshare/core/browser/net_path.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';

import '../../support/browser_client.dart';
import '../../support/raw_http.dart';
import '../../support/world.dart';

const BrowserPage page = BrowserPage(
  html: '<p>seite</p>',
  script: 'js();',
  wire: 'wire();',
  cipher: 'aes();',
  style: 'p{}',
);
const AnnounceLimits limits = AnnounceLimits(maxBytes: 1000, maxFiles: 3, maxTextBytes: 100);

/// Kleine Chunks: mehrere Chunks je Datei schon mit wenigen Bytes.
const int chunk = 4;

NetPath loopPath([int prefix = 24]) =>
    NetPath(way: NetWay.wifi, address: InternetAddress.loopbackIPv4, prefixLength: prefix);

/// Anfrage-Zeile ohne Inhalt; Antwort leer = getrennt ohne ein Byte.
Future<Uint8List> raw(BrowserServer server, String line, {String source = '127.0.0.1'}) => rawSend(
  server.url.port,
  ascii.encode('$line\r\nHost: x\r\nConnection: close\r\nContent-Length: 0\r\n\r\n'),
  source: source,
);

/// Anfrage, deren Inhalt nur zu einem Byte ankommt (langsamer Absender); hält die Verbindung.
Future<Socket> hold(
  BrowserServer server,
  String method,
  String route, {
  int length = browserWireOverhead,
  String source = '127.0.0.1',
}) async {
  final Socket socket = await Socket.connect(
    InternetAddress.loopbackIPv4,
    server.url.port,
    sourceAddress: source,
  );
  socket.add(
    ascii.encode(
      '$method /${server.url.pathSegments.first}/$route HTTP/1.1\r\nHost: x\r\n'
      'Content-Length: $length\r\n\r\n',
    ),
  );
  socket.add(<int>[0]);
  await socket.flush();
  return socket;
}

/// Alle Bytes bis zum Trennen durch den Server.
Future<List<int>> untilClosed(Socket socket) =>
    socket.fold(<int>[], (List<int> all, Uint8List bytes) => all..addAll(bytes));

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('browser'));
  tearDown(() async => dir.delete(recursive: true));

  Future<BrowserServer> receiver({
    Future<bool> Function(Announcement)? decide,
    Duration idle = const Duration(seconds: 30),
    Duration decisionTimeout = const Duration(seconds: 30),
    Duration requestLimit = config.browserRequestLimit,
    NetPath? path,
    PeerPolicy policy = testPolicy,
  }) => BrowserServer.start(
    path: path ?? loopPath(),
    offer: ReceiveOffer(limits: limits, dir: dir, decide: decide ?? (_) async => true),
    page: page,
    policy: policy,
    idle: idle,
    decisionTimeout: decisionTimeout,
    requestLimit: requestLimit,
    chunkBytes: chunk,
  );

  Future<BrowserServer> sender(List<OfferedFile> files, {String? text}) => BrowserServer.start(
    path: loopPath(),
    offer: SendOffer(files: files, text: text),
    page: page,
    policy: testPolicy,
    chunkBytes: chunk,
  );

  group('Seite und Link (D42 N6)', () {
    test(
      'Schlüssel nur im Fragment; Seite und Skripte nur unter dem Token; strenge Kopfzeilen',
      () async {
        final BrowserServer server = await receiver();
        final Uri url = server.url;
        expect(url.pathSegments.first, hasLength(32));
        expect(parseSessionKey(url.fragment), hasLength(32));
        final BrowserClient c = BrowserClient(url);
        final Reply html = await c.call('GET', '');
        expect(html.status, 200);
        expect(html.text, '<p>seite</p>');
        final String csp = html.headers.value('content-security-policy')!;
        expect(csp, contains("default-src 'none'"));
        expect(csp, contains("script-src 'self'"));
        expect(csp, contains("form-action 'none'"));
        expect(html.headers.value('x-content-type-options'), 'nosniff');
        expect(html.headers.value('referrer-policy'), 'no-referrer');
        expect(html.headers.value('cache-control'), 'no-store');
        expect((await c.call('GET', 'app.js')).text, 'js();');
        expect((await c.call('GET', 'wire.js')).text, 'wire();');
        expect((await c.call('GET', 'noble-aes.js')).text, 'aes();');
        expect((await c.call('GET', 'app.css')).text, 'p{}');
        final Map<String, Object?> info = await c.info();
        expect(info['mode'], 'receive');
        expect(info['maxBytes'], 1000);
        expect(info['chunkBytes'], chunk);
        await server.stop();
      },
    );

    test('Info ist verschlüsselt; ohne gültigen Schlüssel: kein Byte', () async {
      final BrowserServer server = await receiver();
      final BrowserClient c = BrowserClient(server.url);
      final Reply sealed = await c.call(
        'POST',
        'info',
        body: await c.wire.seal(BrowserClient.infoUp, const <int>[]),
      );
      expect(sealed.headers.contentType!.mimeType, 'application/octet-stream');
      expect(
        () => jsonDecode(utf8.decode(sealed.body, allowMalformed: true)),
        throwsFormatException,
      );
      final WireSession wrong = WireSession(key: randomBytes(32), token: c.wire.token);
      final String token = c.wire.token;
      final Uint8List body = await wrong.seal(BrowserClient.infoUp, const <int>[]);
      final Uint8List reply = await rawSend(server.url.port, <int>[
        ...ascii.encode(
          'POST /$token/info HTTP/1.1\r\nHost: x\r\nContent-Length: ${body.length}\r\n\r\n',
        ),
        ...body,
      ]);
      expect(reply, isEmpty);
      await server.stop();
    });

    test(
      'Falsches Token, falscher Pfad, alte Pfade oder falsche Methode: kein Byte (D26)',
      () async {
        final BrowserServer server = await receiver();
        final String token = server.url.pathSegments.first;
        final String wrong = token.replaceRange(0, 1, token.startsWith('0') ? '1' : '0');
        for (final String line in <String>[
          'GET /$wrong/ HTTP/1.1',
          'GET / HTTP/1.1',
          'GET /favicon.ico HTTP/1.1',
          'GET /$token/info HTTP/1.1',
          'POST /$token/info?x=1 HTTP/1.1',
          'GET /%ff/ HTTP/1.1',
          'GET /$token/%ff HTTP/1.1',
          'DELETE /$token/info HTTP/1.1',
          'PUT /$token/file/0 HTTP/1.1',
          'POST /$token/get/0/0 HTTP/1.1',
          'POST /$token/done HTTP/1.1',
          'POST /$token/info HTTP/1.1',
        ]) {
          expect(await raw(server, line), isEmpty, reason: line);
        }
        await server.stop();
      },
    );
  });

  group('Empfang', () {
    test('Ankündigung → Rückfrage → Chunks der Reihe nach → Ergebnis, danach zu', () async {
      Announcement? asked;
      final BrowserServer server = await receiver(
        decide: (Announcement a) async {
          asked = a;
          return true;
        },
      );
      final BrowserClient c = BrowserClient(server.url);
      final Reply ok = await c.announce(<String, Object?>{
        'sender': 'Max',
        'text': 'hallo',
        'files': <Object?>[
          <String, Object?>{'name': 'a.txt', 'size': 6},
          <String, Object?>{'name': '../b.bin', 'size': 0},
        ],
      });
      expect(ok.status, 204);
      expect(asked!.sender, 'Max');
      expect((await c.put(0, 0, utf8.encode('abcd'), last: false)).status, 204);
      expect((await c.put(0, 1, utf8.encode('ef'), last: true)).status, 204);
      expect((await c.put(1, 0, const <int>[], last: true)).status, 204);
      final Received received = await server.outcome as Received;
      expect(received.sender, 'Max');
      expect(received.text, 'hallo');
      expect(received.files.map((ReceivedFile f) => f.name), <String>['a.txt', 'b.bin']);
      expect(await File(received.files.first.path).readAsString(), 'abcdef');
      expect(received.files[1].size, 0);
      // Nach dem ersten erfolgreichen Empfang ist der Port zu.
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, server.url.port),
        throwsA(isA<SocketException>()),
      );
    });

    test('Nur Text: fertig mit der Zusage', () async {
      final BrowserServer server = await receiver();
      expect(
        (await BrowserClient(server.url).announce(<String, Object?>{'text': 'x'})).status,
        204,
      );
      final Received r = await server.outcome as Received;
      expect(r.text, 'x');
      expect(r.files, isEmpty);
    });

    test('Abgelehnt oder ohne Antwort: 403, Sitzung endet', () async {
      final BrowserServer no = await receiver(decide: (_) async => false);
      expect((await BrowserClient(no.url).announce(<String, Object?>{'text': 'x'})).status, 403);
      expect(await no.outcome, isA<Declined>());

      final BrowserServer silent = await receiver(
        decide: (_) => Completer<bool>().future,
        decisionTimeout: const Duration(milliseconds: 100),
      );
      expect(
        (await BrowserClient(silent.url).announce(<String, Object?>{'text': 'x'})).status,
        403,
      );
      expect(await silent.outcome, isA<Declined>());
    });

    test('Ankündigung ohne gültige Entschlüsselung sperrt die Sitzung nicht (N6)', () async {
      int asked = 0;
      final BrowserServer server = await receiver(
        decide: (_) async {
          asked++;
          return true;
        },
      );
      final BrowserClient c = BrowserClient(server.url);
      final List<int> json = utf8.encode(jsonEncode(<String, Object?>{'text': 'x'}));
      final WireSession stranger = WireSession(key: randomBytes(32), token: c.wire.token);
      Future<Uint8List> post(List<int> body) => rawSend(server.url.port, <int>[
        ...ascii.encode(
          'POST /${c.wire.token}/announce HTTP/1.1\r\nHost: x\r\nContent-Length: ${body.length}\r\n\r\n',
        ),
        ...body,
      ]);
      // Fremder Schlüssel, falsche Stelle (AAD), Klartext, verändertes Chiffrat: nichts.
      final Uint8List tampered = await c.wire.seal(BrowserClient.announceUp, json);
      tampered[tampered.length - 1] ^= 1;
      for (final List<int> bad in <List<int>>[
        await stranger.seal(BrowserClient.announceUp, json),
        await c.wire.seal(BrowserClient.infoUp, json),
        await c.wire.seal(const WireSlot(WireDirection.down, WireOp.announce), json),
        json,
        tampered,
      ]) {
        expect(await post(bad), isEmpty);
      }
      expect(asked, 0);
      expect((await c.announce(<String, Object?>{'text': 'x'})).status, 204);
      expect(asked, 1);
      expect(await server.outcome, isA<Received>());
    });

    test('Ungültige Ankündigung (gültig verschlüsselt): 400; Upload ohne Zusage: 409', () async {
      final BrowserServer server = await receiver();
      final BrowserClient c = BrowserClient(server.url);
      expect((await c.put(0, 0, <int>[1], last: true)).status, 409);
      expect(
        (await c.call(
          'POST',
          'announce',
          body: await c.wire.seal(BrowserClient.announceUp, utf8.encode('{')),
        )).status,
        400,
      );
      expect((await c.announce(<String, Object?>{'text': 'x' * 101})).status, 400);
      await server.stop();
      expect(await server.outcome, isA<Stopped>());
    });

    test('Chunks: falsche AAD, Sprung, Wiederholung, falsche Länge (N6)', () async {
      final BrowserServer server = await receiver();
      final BrowserClient c = BrowserClient(server.url);
      await c.announce(<String, Object?>{
        'files': <Object?>[
          <String, Object?>{'name': 'a', 'size': 6},
          <String, Object?>{'name': 'b', 'size': 1},
        ],
      });
      Future<Uint8List> putRaw(
        int file,
        int index,
        List<int> body,
      ) => rawSend(server.url.port, <int>[
        ...ascii.encode(
          'PUT /${c.wire.token}/file/$file/$index HTTP/1.1\r\nHost: x\r\nContent-Length: ${body.length}\r\n\r\n',
        ),
        ...body,
      ]);
      final List<int> abcd = utf8.encode('abcd');
      // Für Chunk 1 bzw. Datei 1 bzw. „letzter" bzw. Gegenrichtung versiegelt, als Chunk 0 gesendet.
      for (final WireSlot wrong in <WireSlot>[
        BrowserClient.chunk(WireDirection.up, WireOp.file, 0, 1, last: false),
        BrowserClient.chunk(WireDirection.up, WireOp.file, 1, 0, last: false),
        BrowserClient.chunk(WireDirection.up, WireOp.file, 0, 0, last: true),
        BrowserClient.chunk(WireDirection.down, WireOp.file, 0, 0, last: false),
        BrowserClient.chunk(WireDirection.up, WireOp.get, 0, 0, last: false),
      ]) {
        expect(await putRaw(0, 0, await c.wire.seal(wrong, abcd)), isEmpty);
      }
      expect(File('${dir.path}/0.part').existsSync(), isFalse);
      // Sprung nach vorn: 409.
      expect((await c.put(0, 1, utf8.encode('ef'), last: true)).status, 409);
      // Falsche Länge: 400.
      expect((await c.put(0, 0, utf8.encode('abc'), last: false)).status, 400);
      expect((await c.put(0, 0, abcd, last: false)).status, 204);
      // Wiederholung (Antwort verloren): Erfolg, aber nicht doppelt geschrieben.
      expect((await c.put(0, 0, utf8.encode('XXXX'), last: false)).status, 204);
      expect(File('${dir.path}/0.part').readAsStringSync(), 'abcd');
      // Ungültige Nummern: 400.
      expect((await c.put(7, 0, <int>[1], last: true)).status, 400);
      expect((await c.put(0, 9, <int>[1], last: true)).status, 400);
      expect((await c.put(0, 1, utf8.encode('ef'), last: true)).status, 204);
      expect((await c.put(1, 0, <int>[7], last: true)).status, 204);
      final Received r = await server.outcome as Received;
      expect(
        File(r.files[0].path).readAsStringSync(),
        'abcd'
        'ef',
      );
    });

    test('Abbruch mitten im Empfang: keine Teildatei bleibt', () async {
      final BrowserServer server = await receiver();
      final BrowserClient c = BrowserClient(server.url);
      await c.announce(<String, Object?>{
        'files': <Object?>[
          <String, Object?>{'name': 'a', 'size': 6},
        ],
      });
      expect((await c.put(0, 0, utf8.encode('abcd'), last: false)).status, 204);
      await server.stop();
      expect(dir.listSync(), isEmpty);
    });

    test('Zwei gültige Ankündigungen gleichzeitig: nur eine Rückfrage; danach 409', () async {
      int asked = 0;
      final Completer<bool> answer = Completer<bool>();
      final BrowserServer server = await receiver(
        decide: (_) {
          asked++;
          return answer.future;
        },
      );
      final BrowserClient c = BrowserClient(server.url);
      final Future<Reply> first = c.announce(<String, Object?>{'text': 'x'});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final Reply second = await c.announce(<String, Object?>{'text': 'y'});
      expect(second.status, 409);
      expect(asked, 1);
      answer.complete(true);
      expect((await first).status, 204);
      expect((await server.outcome as Received).text, 'x');
    });

    test('Abgewiesener großer Inhalt wird nicht gelesen, sondern getrennt', () async {
      final BrowserServer server = await receiver();
      final String token = server.url.pathSegments.first;
      final Uint8List reply = await rawSend(
        server.url.port,
        ascii.encode(
          'PUT /$token/file/0/0 HTTP/1.1\r\nHost: x\r\nContent-Length: 999999999\r\n\r\nabc',
        ),
      );
      expect(reply, isEmpty);
      await server.stop();
    });

    test('Wer nur das Token kennt, hält keinen Chunk fest (N6)', () async {
      final BrowserServer server = await receiver();
      final BrowserClient c = BrowserClient(server.url);
      await c.announce(<String, Object?>{
        'files': <Object?>[
          <String, Object?>{'name': 'a', 'size': 6},
        ],
      });
      final Socket stranger = await hold(
        server,
        'PUT',
        'file/0/0',
        length: 4 + browserWireOverhead,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect((await c.put(0, 0, utf8.encode('abcd'), last: false)).status, 204);
      expect((await c.put(0, 1, utf8.encode('ef'), last: true)).status, 204);
      expect(await server.outcome, isA<Received>());
      stranger.destroy();
    });

    test('Pfad mit Nicht-ASCII-Zeichen in Token-Länge: getrennt ohne Byte', () async {
      final BrowserServer server = await receiver();
      expect(await raw(server, 'GET /${'%C3%A4' * 32}/ HTTP/1.1'), isEmpty);
      await server.stop();
    });

    test('Langsamer kleiner Inhalt: nach der Frist getrennt', () async {
      final BrowserServer server = await receiver(requestLimit: const Duration(milliseconds: 200));
      final Socket slow = await hold(server, 'POST', 'info');
      expect(await untilClosed(slow).timeout(const Duration(seconds: 3)), isEmpty);
      await server.stop();
    });

    test('Leerlauf greift, auch wenn ein Fremder mit Token eine Anfrage offen hält', () async {
      final BrowserServer server = await receiver(idle: const Duration(milliseconds: 300));
      final Socket slow = await hold(server, 'POST', 'info');
      expect(await server.outcome.timeout(const Duration(seconds: 3)), isA<IdleTimeout>());
      slow.destroy();
    });

    test('Höchstens ${config.browserMaxRequests} Anfragen gleichzeitig', () async {
      final BrowserServer server = await receiver();
      final String token = server.url.pathSegments.first;
      final List<Socket> slow = <Socket>[
        for (int i = 0; i < config.browserMaxRequests; i++)
          await hold(server, 'POST', 'info', source: '127.0.0.${1 + i ~/ 4}'),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await raw(server, 'GET /$token/ HTTP/1.1', source: '127.0.0.9'), isEmpty);
      for (final Socket s in slow) {
        s.destroy();
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await raw(server, 'GET /$token/ HTTP/1.1'), isNotEmpty);
      await server.stop();
    });

    test('Leerlauf: Sitzung endet von selbst, Port zu', () async {
      final BrowserServer server = await receiver(idle: const Duration(milliseconds: 200));
      expect(await server.outcome, isA<IdleTimeout>());
      await expectLater(
        Socket.connect(InternetAddress.loopbackIPv4, server.url.port),
        throwsA(isA<SocketException>()),
      );
    });
  });

  group('Absender und Verbindungen (N7, N8)', () {
    test('Außerhalb des Subnetzes der Schnittstelle: kein Byte; Präfix /16 lässt ihn zu', () async {
      final BrowserServer narrow = await receiver();
      final String token = narrow.url.pathSegments.first;
      expect(await raw(narrow, 'GET /$token/ HTTP/1.1', source: '127.0.1.5'), isEmpty);
      expect(await raw(narrow, 'GET /$token/ HTTP/1.1', source: '127.0.0.9'), isNotEmpty);
      await narrow.stop();
      final BrowserServer wide = await receiver(path: loopPath(16));
      final String wideToken = wide.url.pathSegments.first;
      expect(await raw(wide, 'GET /$wideToken/ HTTP/1.1', source: '127.0.1.5'), isNotEmpty);
      await wide.stop();
    });

    test('Fremde Adresse (nicht privat): kein Byte', () async {
      final BrowserServer server = await receiver(
        // Ohne Test-Regel gilt Loopback nicht als privates Netz.
        policy: const PeerPolicy(allowLoopback: false),
      );
      final String token = server.url.pathSegments.first;
      expect(await raw(server, 'GET /$token/ HTTP/1.1'), isEmpty);
      await server.stop();
    });

    test('Obergrenze offener Verbindungen je Absender und je Sitzung', () async {
      final BrowserServer server = await receiver();
      final String token = server.url.pathSegments.first;
      Future<Socket> open(String source) =>
          Socket.connect('127.0.0.1', server.url.port, sourceAddress: source);
      final List<Socket> mine = <Socket>[
        for (int i = 0; i < config.browserMaxConnectionsPerPeer; i++) await open('127.0.0.2'),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // Weitere vom selben Absender: getrennt; ein anderer Absender kommt durch.
      expect(await raw(server, 'GET /$token/ HTTP/1.1', source: '127.0.0.2'), isEmpty);
      expect(await raw(server, 'GET /$token/ HTTP/1.1', source: '127.0.0.3'), isNotEmpty);
      // Eine schließen → wieder Platz.
      mine.removeLast().destroy();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await raw(server, 'GET /$token/ HTTP/1.1', source: '127.0.0.2'), isNotEmpty);
      // Je Sitzung: mit anderen Absendern auffüllen.
      final List<Socket> others = <Socket>[
        for (int i = 0; i < config.browserMaxConnections - mine.length; i++)
          await open('127.0.0.${10 + i ~/ config.browserMaxConnectionsPerPeer}'),
      ];
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await raw(server, 'GET /$token/ HTTP/1.1', source: '127.0.0.99'), isEmpty);
      for (final Socket s in <Socket>[...mine, ...others]) {
        s.destroy();
      }
      await server.stop();
    });
  });

  group('Senden', () {
    test(
      'Info listet nur die gewählten Dateien; Chunks verschlüsselt; „fertig" erst nach allem',
      () async {
        final File a = File('${dir.path}/quelle-a')..writeAsStringSync('<script>x</script>');
        final File b = File('${dir.path}/quelle-b')..writeAsBytesSync(<int>[9, 8]);
        final BrowserServer server = await sender(<OfferedFile>[
          OfferedFile(path: a.path, name: 'x.html', size: 18),
          OfferedFile(path: b.path, name: 'ä b.bin', size: 2),
        ]);
        final BrowserClient c = BrowserClient(server.url);
        final Map<String, Object?> info = await c.info();
        expect(info['mode'], 'send');
        expect(info['files'], <Object?>[
          <String, Object?>{'name': 'x.html', 'size': 18},
          <String, Object?>{'name': 'ä b.bin', 'size': 2},
        ]);
        final BytesBuilder got = BytesBuilder();
        for (int i = 0; i < 5; i++) {
          got.add(await c.get(0, i, last: i == 4));
        }
        expect(utf8.decode(got.takeBytes()), '<script>x</script>');
        // Noch nicht alles: 409.
        expect((await c.done()).status, 409);
        expect(await c.get(1, 0, last: true), <int>[9, 8]);
        // Wiederholter Abruf geht (Netzfehler im Browser).
        expect(await c.get(1, 0, last: true), <int>[9, 8]);
        expect((await c.done()).status, 204);
        expect(await server.outcome, isA<Delivered>());
        expect(a.existsSync(), isTrue, reason: 'Quelle gehört dem Aufrufer');
      },
    );

    test('Abruf mit falscher AAD oder fremdem Schlüssel: kein Byte; Hochladen gibt es nicht', () async {
      final File a = File('${dir.path}/q')..writeAsStringSync('abcdef');
      final BrowserServer server = await sender(<OfferedFile>[
        OfferedFile(path: a.path, name: 'a', size: 6),
      ]);
      final BrowserClient c = BrowserClient(server.url);
      final WireSession stranger = WireSession(key: randomBytes(32), token: c.wire.token);
      for (final Uint8List body in <Uint8List>[
        await c.wire.seal(
          BrowserClient.chunk(WireDirection.up, WireOp.get, 0, 1, last: true),
          const <int>[],
        ),
        await c.wire.seal(
          BrowserClient.chunk(WireDirection.up, WireOp.get, 0, 0, last: true),
          const <int>[],
        ),
        await stranger.seal(
          BrowserClient.chunk(WireDirection.up, WireOp.get, 0, 0, last: false),
          const <int>[],
        ),
      ]) {
        final Uint8List reply = await rawSend(server.url.port, <int>[
          ...ascii.encode(
            'POST /${c.wire.token}/get/0/0 HTTP/1.1\r\nHost: x\r\nContent-Length: ${body.length}\r\n\r\n',
          ),
          ...body,
        ]);
        expect(reply, isEmpty);
      }
      expect(await raw(server, 'POST /${c.wire.token}/announce HTTP/1.1'), isEmpty);
      await server.stop();
    });

    test('Nur Text: steht in der verschlüsselten Info; fertig mit der Meldung', () async {
      final BrowserServer server = await sender(const <OfferedFile>[], text: 'geheim');
      final BrowserClient c = BrowserClient(server.url);
      expect((await c.info())['text'], 'geheim');
      expect((await c.done()).status, 204);
      expect(await server.outcome, isA<Delivered>());
    });
  });
}
