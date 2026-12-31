// WHAT: Misst Schlüsselableitung und Chunk-Verschlüsselung auf diesem Gerät (PLAN R5).
// WHY: Krypto ist reines Dart; ob das Tempo reicht, lässt sich nur messen, nicht schätzen.
// USAGE: dart run tool/bench_crypto.dart   (aussagekräftig nur als AOT: dart compile exe)

import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/protocol/codec.dart';

Future<void> main() async {
  final Stopwatch watch = Stopwatch()..start();
  await deriveMaster('eins zwei drei vier fünf sechs sieben', KdfParams.fresh());
  stdout.writeln('Argon2id (Voreinstellung aus Config): ${watch.elapsedMilliseconds} ms');

  final Uint8List dek = randomBytes(32);
  final String itemId = randomId();
  final Uint8List plain = randomBytes(config.chunkBytes);
  watch
    ..reset()
    ..start();
  final Uint8List sealed = await sealChunk(
    dek: dek,
    itemId: itemId,
    index: 0,
    isLast: true,
    plaintext: plain,
  );
  final int sealMs = watch.elapsedMilliseconds;
  watch
    ..reset()
    ..start();
  await openChunk(dek: dek, itemId: itemId, index: 0, isLast: true, sealed: sealed);
  final int openMs = watch.elapsedMilliseconds;
  final double mib = config.chunkBytes / (1024 * 1024);
  stdout
    ..writeln('AES-256-GCM verschlüsseln: ${(mib * 1000 / sealMs).toStringAsFixed(1)} MiB/s')
    ..writeln('AES-256-GCM entschlüsseln: ${(mib * 1000 / openMs).toStringAsFixed(1)} MiB/s');
}
