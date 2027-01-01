// WHAT: Entschlüsselungsseite: CSP passt zum Code; der Code der Seite liest, was die App schreibt.
// WHY: Node: führt genau das JavaScript der Seite mit WebCrypto aus (gleiche Schnittstelle wie im Browser).  Fehlt Node, wird übersprungen (mit Hinweis).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/filename.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/publiclink/link_payload.dart';

import '../../../tool/publiclink_csp.dart';

const String _harness = r'''
const fs = require('fs'), path = require('path'), vm = require('vm');
const [page, dir, linkId, keyText] = process.argv.slice(2);
const js = fs.readFileSync(page, 'utf8').match(/<script>([\s\S]*?)<\/script>/)[1];
vm.runInThisContext(js);
const api = globalThis.SimpleShareLink;
(async () => {
  try {
    const keys = await api.deriveKeys(api.parseKey(keyText));
    const fetchBytes = async (name) => new Uint8Array(fs.readFileSync(path.join(dir, name)));
    const head = await api.openHead(keys, linkId, await fetchBytes('head.bin'));
    const files = [];
    for (const [i, f] of head.files.entries()) {
      const hash = require('crypto').createHash('sha256');
      await api.readFile(keys, linkId, head, i, fetchBytes, (p) => { hash.update(p); });
      files.push({ name: f.name, mime: f.mime, size: f.size, sha256: hash.digest('hex') });
    }
    console.log(JSON.stringify({ kind: head.kind, size: head.size, files }));
  } catch (e) {
    console.log(JSON.stringify({ error: e.kind || String(e) }));
  }
})();
''';

/// Schreibt einen Link wie `LinkPublisher` (gleiche Funktionen) in [dir].
Future<({String linkId, String keyText, LinkKeys keys})> _writeLink(
  Directory dir,
  LinkPayload payload,
) async {
  final String linkId = randomId();
  final Uint8List key = randomBytes(32);
  final LinkKeys keys = await LinkKeys.derive(key);
  final DateTime now = DateTime.now().toUtc();
  final LinkHead head = LinkHead(
    kind: payload.kind,
    files: payload.files,
    chunkSize: config.linkMinChunkBytes,
    createdAt: now,
    expiresAt: now.add(const Duration(days: 7)),
  );
  await File(p.join(dir.path, 'head.bin')).writeAsBytes(await sealLinkHead(keys, linkId, head));
  final List<Uint8List> data = <Uint8List>[
    for (final LinkPart part in payload.parts) await part.file.readAsBytes(),
  ];
  for (final LinkChunk c in head.chunks) {
    await File(p.join(dir.path, LinkPaths.chunk(linkId, c.index).split('/').last)).writeAsBytes(
      await sealLinkChunk(
        keys,
        linkId,
        c.index,
        isLast: c.isLastOfFile,
        plaintext: Uint8List.sublistView(data[c.file], c.offset, c.offset + c.length),
      ),
    );
  }
  final String keyText = Uri.parse(shareableLink(Uri.parse('https://x.example/'), key)).fragment;
  return (linkId: linkId, keyText: keyText, keys: keys);
}

Future<Map<String, Object?>> _expected(LinkPayload payload) async => <String, Object?>{
  'kind': payload.kind.name,
  'size': payload.size,
  'files': <Object?>[
    for (final LinkPart part in payload.parts)
      <String, Object?>{
        ...part.meta.toJson(),
        'sha256': sha256.convert(await part.file.readAsBytes()).toString(),
      },
  ],
};

Future<String?> _node(Directory dir, String script, List<String> args) async {
  final File file = File(p.join(dir.path, 'script.js'))..writeAsStringSync(script);
  try {
    final ProcessResult r = await Process.run('node', <String>[
      file.path,
      File(pagePath).absolute.path,
      ...args,
    ]);
    expect(r.exitCode, 0, reason: '${r.stderr}');
    return (r.stdout as String).trim();
  } on ProcessException {
    return null;
  }
}

Future<Map<String, Object?>?> _runPage(Directory dir, String linkId, String keyText) async {
  final String? out = await _node(dir, _harness, <String>[dir.path, linkId, keyText]);
  return out == null ? null : jsonDecode(out) as Map<String, Object?>;
}

/// Führt [body] mit `api` = SimpleShareLink aus; [body] gibt das Ergebnis per console.log aus.
Future<Object?> _api(Directory dir, String body, {List<String> args = const <String>[]}) async {
  final String? out = await _node(dir, '''
const fs = require('fs'), vm = require('vm');
const js = fs.readFileSync(process.argv[2], 'utf8').match(/<script>([\\s\\S]*?)<\\/script>/)[1];
vm.runInThisContext(js);
const api = globalThis.SimpleShareLink;
const args = process.argv.slice(3);
(async () => { $body })();
''', args);
  return out == null ? null : jsonDecode(out);
}

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('page_test'));
  tearDown(() => dir.delete(recursive: true));

  test('CSP erlaubt genau den Code der Seite (sonst: dart run tool/publiclink_csp.dart)', () {
    final String html = File(pagePath).readAsStringSync();
    expect(withHashes(html), html);
    expect(html, isNot(contains(RegExp(r'<script[^>]+src='))), reason: 'keine fremden Skripte');
    expect(html, contains("connect-src 'self'"));
    expect(html, contains("default-src 'none'"));
  });

  test('Seite entschlüsselt, was die App schreibt (2 Chunks, mehrere, Text, leer)', () async {
    final Uint8List original = randomBytes(config.linkMinChunkBytes + 12345);
    final List<LinkSource> several = <LinkSource>[
      for (final (int i, int size) in <int>[config.linkMinChunkBytes * 2 + 1, 0, 77].indexed)
        LinkSource(
          path: (await File(p.join(dir.path, 'f$i')).writeAsBytes(randomBytes(size))).path,
          name: 'Foto.jpg',
          mime: 'image/jpeg',
        ),
    ];
    final File source = await File(p.join(dir.path, 'Bericht.pdf')).writeAsBytes(original);
    final Map<String, LinkPayload> cases = <String, LinkPayload>{
      'datei': await prepareLinkPayload(
        LinkFiles(<LinkSource>[LinkSource(path: source.path, name: 'Bericht.pdf')]),
        dir,
        DateTime.utc(2026),
      ),
      'mehrere': await prepareLinkPayload(LinkFiles(several), dir, DateTime.utc(2026)),
      'text': await prepareLinkPayload(const LinkText('Grüße ✓'), dir, DateTime.utc(2026)),
      'leer': await prepareLinkPayload(const LinkText(''), dir, DateTime.utc(2026)),
    };
    for (final MapEntry<String, LinkPayload> c in cases.entries) {
      final Directory linkDir = await Directory(p.join(dir.path, c.key)).create();
      final ({String linkId, String keyText, LinkKeys keys}) link = await _writeLink(
        linkDir,
        c.value,
      );
      final Map<String, Object?>? got = await _runPage(linkDir, link.linkId, link.keyText);
      if (got == null) {
        markTestSkipped('node fehlt – Seite nicht ausgeführt');
        return;
      }
      expect(got, await _expected(c.value), reason: c.key);

      // Falscher Schlüssel und fehlender letzter Chunk werden erkannt.
      final String wrongKey = Uri.parse(
        shareableLink(Uri.parse('https://x.example/'), randomBytes(32)),
      ).fragment;
      expect(await _runPage(linkDir, link.linkId, wrongKey), <String, Object?>{'error': 'broken'});
    }
    final Directory twoChunks = Directory(p.join(dir.path, 'datei'));
    final List<FileSystemEntity> chunks = twoChunks
        .listSync()
        .where((FileSystemEntity e) => p.basename(e.path).startsWith('chunk-'))
        .toList();
    expect(chunks, hasLength(2));
  });

  test('Seite: Link-ID und Schlüssel nur in erwarteter Form', () async {
    final Directory linkDir = await Directory(p.join(dir.path, 'x')).create();
    final ({String linkId, String keyText, LinkKeys keys}) link = await _writeLink(
      linkDir,
      await prepareLinkPayload(const LinkText('a'), dir, DateTime.utc(2026)),
    );
    final Map<String, Object?>? got = await _runPage(linkDir, link.linkId, '${link.keyText}=');
    if (got == null) {
      markTestSkipped('node fehlt');
      return;
    }
    expect(got, <String, Object?>{'error': 'badLink'});
  });

  test('Seite bereinigt Dateinamen wie die App (L2)', () async {
    final List<String> names = <String>[
      'rechnung\u202Efdp.exe',
      '.bashrc',
      'a.txt. ',
      r'..\..\x.txt',
      'a<b>:c.txt',
      'normal.pdf',
      'NUL.txt',
      'com1 .log',
      '${'ä' * 150}.jpeg',
      'x' * 255,
    ];
    final Object? got = await _api(
      dir,
      'console.log(JSON.stringify(JSON.parse(args[0]).map(api.safeName)));',
      args: <String>[jsonEncode(names)],
    );
    if (got == null) {
      markTestSkipped('node fehlt');
      return;
    }
    expect(got, names.map(sanitizeFileName).toList());
  });

  test('Seite: vertauschte oder fremde Chunks und kaputte Köpfe → beschädigt', () async {
    final List<LinkSource> sources = <LinkSource>[
      for (final (int i, int size) in <int>[config.linkMinChunkBytes, 5].indexed)
        LinkSource(
          path: (await File(p.join(dir.path, 'm$i')).writeAsBytes(randomBytes(size))).path,
          name: 'm$i.bin',
        ),
    ];
    final Directory linkDir = await Directory(p.join(dir.path, 'm')).create();
    final ({String linkId, String keyText, LinkKeys keys}) link = await _writeLink(
      linkDir,
      await prepareLinkPayload(LinkFiles(sources), dir, DateTime.utc(2026)),
    );
    File chunk(int i) =>
        File(p.join(linkDir.path, LinkPaths.chunk(link.linkId, i).split('/').last));
    final Uint8List c0 = await chunk(0).readAsBytes();
    final Uint8List c1 = await chunk(1).readAsBytes();
    // Beide Chunks sind „letzter ihrer Datei“; nur die Nummer in der AAD trennt die Dateien.
    await chunk(0).writeAsBytes(c1);
    await chunk(1).writeAsBytes(c0);
    final Map<String, Object?>? swapped = await _runPage(linkDir, link.linkId, link.keyText);
    if (swapped == null) {
      markTestSkipped('node fehlt');
      return;
    }
    expect(swapped, <String, Object?>{'error': 'broken'});
    await chunk(0).writeAsBytes(c0);
    await chunk(1).writeAsBytes(c1);
    expect(await _runPage(linkDir, link.linkId, link.keyText), isNot(contains('error')));

    // Richtige Nummer, falsches „letzter seiner Datei“; gleiche Nummer aus einem anderen Link.
    final List<Uint8List> forged = <Uint8List>[
      await sealLinkChunk(link.keys, link.linkId, 1, isLast: false, plaintext: Uint8List(5)),
      await sealLinkChunk(
        await LinkKeys.derive(randomBytes(32)),
        link.linkId,
        1,
        isLast: true,
        plaintext: Uint8List(5),
      ),
      await sealLinkChunk(link.keys, randomId(), 1, isLast: true, plaintext: Uint8List(5)),
    ];
    for (final Uint8List bytes in forged) {
      await chunk(1).writeAsBytes(bytes);
      expect(await _runPage(linkDir, link.linkId, link.keyText), <String, Object?>{
        'error': 'broken',
      });
    }
    // Fehlender Chunk → kein Ergebnis.
    await chunk(1).delete();
    expect(await _runPage(linkDir, link.linkId, link.keyText), contains('error'));
    await chunk(1).writeAsBytes(c1);

    final File headFile = File(p.join(linkDir.path, 'head.bin'));
    final Map<String, Object?> good = await openJson(
      key: link.keys.head,
      aad: utf8Bytes('ssl/v1/head/${link.linkId}'),
      sealed: await headFile.readAsBytes(),
    );
    final List<Map<String, Object?>> bad = <Map<String, Object?>>[
      <String, Object?>{...good, 'v': 1},
      <String, Object?>{...good, 'chunkCount': 3},
      <String, Object?>{...good, 'kind': 'zip'},
      <String, Object?>{...good, 'files': <Object?>[]},
      <String, Object?>{...good, 'files': 'm0.bin'},
      <String, Object?>{...good, 'kind': 'text'},
      <String, Object?>{...good, 'chunkSize': config.linkMinChunkBytes - 1},
      <String, Object?>{...good, 'expiresAt': good['createdAt']},
      <String, Object?>{
        ...good,
        'files': <Object?>[
          for (int i = 0; i <= config.linkMaxFiles; i++)
            <String, Object?>{'name': 'f$i', 'mime': '', 'size': 0},
        ],
        'chunkCount': config.linkMaxFiles + 1,
      },
      for (final Map<String, Object?> f in <Map<String, Object?>>[
        <String, Object?>{'name': '', 'mime': '', 'size': 0},
        <String, Object?>{'name': 'x' * 256, 'mime': '', 'size': 0},
        <String, Object?>{'name': 'a', 'mime': 'x' * 256, 'size': 0},
        <String, Object?>{'name': 'a', 'mime': '', 'size': -1},
        <String, Object?>{'name': 'a', 'mime': '', 'size': '1'},
        <String, Object?>{'name': 'a', 'mime': ''},
      ])
        <String, Object?>{
          ...good,
          'files': <Object?>[f],
          'chunkCount': 1,
        },
      <String, Object?>{
        ...good,
        'files': <Object?>[
          <String, Object?>{'name': 'a', 'mime': 'x', 'size': 0xFFFFFFFF},
          <String, Object?>{'name': 'b', 'mime': 'x', 'size': 1},
        ],
      },
    ];
    for (final Map<String, Object?> json in bad) {
      await headFile.writeAsBytes(
        await sealJson(
          key: link.keys.head,
          aad: utf8Bytes('ssl/v1/head/${link.linkId}'),
          json: json,
        ),
      );
      expect(await _runPage(linkDir, link.linkId, link.keyText), <String, Object?>{
        'error': 'broken',
      }, reason: '$json');
    }
  });

  test(
    'Seite: „Alle sichern“ in einen Ordner überschreibt nie (Name (2), Ordner gleichen Namens)',
    () async {
      final Object? got = await _api(dir, r'''
const taken = { 'a.txt': 'file', 'a (2).txt': 'file', 'b': 'directory' };
const err = (name) => Object.assign(new Error(name), { name });
const dir = { getFileHandle: async (name, opts) => {
  if (opts && opts.create) { taken[name] = 'file'; return { name }; }
  if (taken[name] === 'directory') { throw err('TypeMismatchError'); }
  if (taken[name]) { return { name }; }
  throw err('NotFoundError');
} };
const out = [];
for (const n of ['a.txt', 'b', 'c.tar.gz', 'c.tar.gz']) { out.push((await api.freeFile(dir, n)).name); }
console.log(JSON.stringify(out));
''');
      if (got == null) {
        markTestSkipped('node fehlt');
        return;
      }
      expect(got, <String>['a (3).txt', 'b (2)', 'c.tar.gz', 'c.tar (2).gz']);
    },
  );

  test('Seite: Typ zum Teilen nur „typ/untertyp“', () async {
    const List<String> types = <String>[
      'image/jpeg',
      'Text/Plain; charset=utf-8',
      'application/octet-stream',
      'x',
      'a/b c',
      '',
    ];
    final Object? got = await _api(
      dir,
      'console.log(JSON.stringify(JSON.parse(args[0]).map(api.shareType)));',
      args: <String>[jsonEncode(types)],
    );
    if (got == null) {
      markTestSkipped('node fehlt');
      return;
    }
    expect(got, <String>['image/jpeg', 'text/plain', 'application/octet-stream', '', '', '']);
  });
}
