// WHAT: Seite „Mit Person in der Nähe teilen" Ende zu Ende (PLAN D42): Node führt genau `noble-aes.js` und `wire.js` der Seite gegen den echten Dart-Server aus – Hoch- und Herunterladen, beide Richtungen der Verschlüsselung (JS → Dart, Dart → JS).
// Fehlt Node, wird übersprungen.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/core/browser/announcement.dart';
import 'package:simpleshare/core/browser/browser_server.dart';
import 'package:simpleshare/core/browser/net_path.dart';
import 'package:simpleshare/core/crypto/bytes.dart';

import '../../support/world.dart';

const String _harness = r'''
const fs = require('fs'), path = require('path'), vm = require('vm');
const [assets, url, mode, arg] = process.argv.slice(2);
for (const f of ['noble-aes.js', 'wire.js']) vm.runInThisContext(fs.readFileSync(path.join(assets, f), 'utf8'));
const W = globalThis.SimpleShareWire;
const u = new URL(url);
const base = u.origin + u.pathname;
async function request(method, p, body) {
  const r = await fetch(base + p, { method, body });
  return { status: r.status, body: new Uint8Array(await r.arrayBuffer()) };
}
// Netz mit Aussetzern: 1. Chunk kommt an, die Antwort geht verloren; 2. Chunk geht gar nicht raus.
let puts = 0;
async function flaky(method, p, body) {
  if (method === 'PUT') {
    puts++;
    if (puts === 1) { await request(method, p, body); throw new Error('Antwort verloren'); }
    if (puts === 3) throw new Error('Netz weg');
  }
  return request(method, p, body);
}
const noPause = () => Promise.resolve();
const sha = (parts) => { const h = require('crypto').createHash('sha256'); parts.forEach((x) => h.update(x)); return h.digest('hex'); };
(async () => {
  const out = {};
  try {
    const s = W.session(W.parseToken(u.pathname), W.parseKey(u.hash.slice(1)), mode === 'flaky' ? flaky : request, noPause);
    const info = await s.info();
    out.mode = info.mode;
    if (mode === 'receive' || mode === 'flaky') {
      const files = JSON.parse(arg);
      out.answer = await s.announce({ sender: 'Max', text: 'hallo ✓', files: files.map((f) => ({ name: f.name, size: f.size })) });
      for (let i = 0; i < files.length; i++) {
        const blob = new Blob([fs.readFileSync(files[i].path)]);
        await s.upload(i, blob, files[i].size, info.chunkBytes, () => {});
      }
    } else if (mode === 'send') {
      out.text = info.text;
      out.files = [];
      for (let i = 0; i < info.files.length; i++) {
        const parts = await s.download(i, info.files[i].size, info.chunkBytes, () => {});
        out.files.push({ name: info.files[i].name, sha256: sha(parts) });
      }
      await s.done();
    } else if (mode === 'tamper') {
      // Antwort der Info mit falscher Richtung bzw. fremdem Schlüssel öffnen: muss scheitern.
      const token = W.parseToken(u.pathname), key = W.parseKey(u.hash.slice(1));
      const sealed = W.seal(key, W.aad(token, 'down', 'info', 0, 0, true), new Uint8Array([1, 2]));
      const tries = [
        () => W.open(key, W.aad(token, 'up', 'info', 0, 0, true), sealed),
        () => W.open(key, W.aad(token, 'down', 'info', 0, 0, false), sealed),
        () => W.open(new Uint8Array(32), W.aad(token, 'down', 'info', 0, 0, true), sealed),
        () => W.open(key, W.aad(token, 'down', 'info', 0, 0, true), sealed.subarray(0, 20)),
      ];
      out.rejected = tries.map((t) => { try { t(); return 'accepted'; } catch (e) { return e.kind; } });
      out.badKeys = ['', 'x', u.hash.slice(1) + '='].map((k) => { try { W.parseKey(k); return 'accepted'; } catch (e) { return e.kind; } });
    }
  } catch (e) {
    out.error = e.kind || String(e);
  }
  console.log(JSON.stringify(out));
})();
''';

final String _assets = p.join(Directory.current.path, 'assets', 'browser');

/// `null` = Node fehlt.
Future<Map<String, Object?>?> _node(Directory dir, Uri url, String mode, [String arg = '']) async {
  final File harness = File(p.join(dir.path, 'harness.js'))..writeAsStringSync(_harness);
  try {
    final ProcessResult r = await Process.run('node', <String>[
      harness.path,
      _assets,
      url.toString(),
      mode,
      arg,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return jsonDecode((r.stdout as String).trim()) as Map<String, Object?>;
  } on ProcessException {
    return null;
  }
}

BrowserPage _page() {
  String read(String name) => File(p.join(_assets, name)).readAsStringSync();
  return BrowserPage(
    html: read('index.html'),
    script: read('app.js'),
    wire: read('wire.js'),
    cipher: read('noble-aes.js'),
    style: read('app.css'),
  );
}

final NetPath _loop = NetPath(
  way: NetWay.wifi,
  address: InternetAddress.loopbackIPv4,
  prefixLength: 8,
);

/// Kleine Chunks: mehrere Chunks ohne große Dateien.  Untergrenze der Seite: 1024.
const int _chunk = 1024;

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('page_e2e'));
  tearDown(() => dir.delete(recursive: true));

  // WHY „flaky": Antwort verloren bzw. Netz kurz weg – die Wiederholung der Seite schreibt jeden
  // Chunk trotzdem genau einmal.
  for (final String mode in <String>['receive', 'flaky']) {
    test('Browser lädt hoch ($mode): Dart entschlüsselt, was die Seite verschlüsselt', () async {
      final Directory inbox = await Directory(p.join(dir.path, 'in')).create();
      final List<Uint8List> contents = <Uint8List>[randomBytes(3 * _chunk + 17), Uint8List(0)];
      final List<Map<String, Object?>> files = <Map<String, Object?>>[
        for (int i = 0; i < contents.length; i++)
          <String, Object?>{
            'name': 'datei-$i.bin',
            'size': contents[i].length,
            'path': (File(p.join(dir.path, 'q$i'))..writeAsBytesSync(contents[i])).path,
          },
      ];
      final BrowserServer server = await BrowserServer.start(
        path: _loop,
        offer: ReceiveOffer(
          limits: const AnnounceLimits(maxBytes: 1 << 20, maxFiles: 5, maxTextBytes: 100),
          dir: inbox,
          decide: (_) async => true,
        ),
        page: _page(),
        policy: testPolicy,
        chunkBytes: _chunk,
      );
      final Map<String, Object?>? got = await _node(dir, server.url, mode, jsonEncode(files));
      if (got == null) {
        markTestSkipped('node fehlt – Seite nicht ausgeführt');
        await server.stop();
        return;
      }
      expect(got, <String, Object?>{'mode': 'receive', 'answer': 'accepted'});
      final Received r = await server.outcome as Received;
      expect(r.sender, 'Max');
      expect(r.text, 'hallo ✓');
      for (int i = 0; i < contents.length; i++) {
        expect(await File(r.files[i].path).readAsBytes(), contents[i]);
      }
    });
  }

  test(
    'Browser lädt herunter: Seite entschlüsselt, was Dart verschlüsselt; danach fertig',
    () async {
      final Uint8List big = randomBytes(2 * _chunk + 5);
      final File a = File(p.join(dir.path, 'a'))..writeAsBytesSync(big);
      final File b = File(p.join(dir.path, 'b'))..writeAsBytesSync(utf8.encode('klein'));
      final BrowserServer server = await BrowserServer.start(
        path: _loop,
        offer: SendOffer(
          files: <OfferedFile>[
            OfferedFile(path: a.path, name: 'groß.bin', size: big.length),
            OfferedFile(path: b.path, name: 'k.txt', size: 5),
          ],
          text: 'Grüße',
        ),
        page: _page(),
        policy: testPolicy,
        chunkBytes: _chunk,
      );
      final Map<String, Object?>? got = await _node(dir, server.url, 'send');
      if (got == null) {
        markTestSkipped('node fehlt – Seite nicht ausgeführt');
        await server.stop();
        return;
      }
      expect(got, <String, Object?>{
        'mode': 'send',
        'text': 'Grüße',
        'files': <Object?>[
          <String, Object?>{'name': 'groß.bin', 'sha256': sha256.convert(big).toString()},
          <String, Object?>{
            'name': 'k.txt',
            'sha256': sha256.convert(utf8.encode('klein')).toString(),
          },
        ],
      });
      expect(await server.outcome, isA<Delivered>());
    },
  );

  test('Seite: falsche AAD, fremder Schlüssel, gekürzt, kaputter Schlüssel → abgelehnt', () async {
    final BrowserServer server = await BrowserServer.start(
      path: _loop,
      offer: const SendOffer(files: <OfferedFile>[], text: 'x'),
      page: _page(),
      policy: testPolicy,
    );
    final Map<String, Object?>? got = await _node(dir, server.url, 'tamper');
    await server.stop();
    if (got == null) {
      markTestSkipped('node fehlt');
      return;
    }
    expect(got['rejected'], <String>['auth', 'auth', 'auth', 'auth']);
    expect(got['badKeys'], <String>['key', 'key', 'key']);
  });

  test('Seite lädt nur eigene Skripte; Schlüssel wird aus der Adresse entfernt', () {
    final String html = File(p.join(_assets, 'index.html')).readAsStringSync();
    final List<String> scripts = RegExp(r'<script src="([^"]+)"')
        .allMatches(html)
        .map((Match m) => m[1]!)
        .toList();
    expect(scripts, <String>['noble-aes.js', 'wire.js', 'app.js']);
    expect(html, isNot(contains(RegExp(r'<script>'))), reason: 'kein Inline-Skript (CSP)');
    expect(File(p.join(_assets, 'app.js')).readAsStringSync(), contains('history.replaceState'));
  });
}
