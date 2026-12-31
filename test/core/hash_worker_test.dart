// WHAT: HashWorker: gleiches Ergebnis wie SHA-256 über alles, auch über die Schlangen-Grenze hinaus.

import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/sync/hash_worker.dart';

void main() {
  test('Chunks der Reihe nach → SHA-256 über alles', () async {
    final List<Uint8List> chunks = List<Uint8List>.generate(
      config.hashQueueChunks * 3,
      (int i) => randomBytes(1000 + i),
    );
    final HashWorker worker = await HashWorker.start();
    for (final Uint8List c in chunks) {
      await worker.add(c);
    }
    final Uint8List expected = Uint8List.fromList(
      hash.sha256.convert(chunks.expand((Uint8List c) => c).toList()).bytes,
    );
    expect(await worker.close(), expected);
  });

  test('ohne Chunks → SHA-256 der leeren Folge', () async {
    final HashWorker worker = await HashWorker.start();
    expect(await worker.close(), Uint8List.fromList(hash.sha256.convert(<int>[]).bytes));
  });

  test('nach kill → kein weiteres Einreihen', () async {
    final HashWorker worker = await HashWorker.start();
    await worker.add(randomBytes(10));
    worker.kill();
    worker.kill();
    expect(() => worker.add(randomBytes(10)), throwsStateError);
  });
}
