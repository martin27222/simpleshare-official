// WHAT: Quelle eines ausgehenden Elements: liefert je Chunk immer dieselben Bytes, gleich in welcher Reihenfolge gefragt wird; der nächste Chunk wird schon vorbereitet, während der aktuelle läuft.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/sync/chunk_source.dart';
import 'package:simpleshare/core/sync/progress.dart';

import '../support/world.dart';

void main() {
  late TestWorld world;
  late TestDevice phone;
  late TestDevice mac;
  late Directory dir;

  setUp(() async {
    world = await TestWorld.start();
    phone = await world.addDevice('Handy');
    mac = await world.addDevice('Mac');
    dir = await Directory.systemTemp.createTemp('quelle');
    addTearDown(() => dir.delete(recursive: true));
  });

  Future<(TestItem, ChunkSource)> source(Uint8List data) async {
    final TestItem item = await TestItem.build(phone, <TestDevice>[mac], data);
    final File file = File('${dir.path}/payload')..writeAsBytesSync(data);
    return (item, (await ChunkSource.open(file, item.manifest))!);
  }

  final Uint8List data = randomBytes(4 * testChunkBytes + 9);

  test('jede Reihenfolge, auch doppelt → genau die Bytes der Verschlüsselung', () async {
    final (TestItem item, ChunkSource src) = await source(data);
    for (final int i in <int>[0, 1, 2, 4, 3, 3, 0, 4]) {
      expect(await src.sealed(i, untimed), item.chunks[i], reason: 'Chunk $i');
    }
    await src.close();
  });

  test('nächster Chunk beginnt, bevor er gefragt wird; Schließen wartet auf ihn', () async {
    final (TestItem _, ChunkSource src) = await source(data);
    final List<(TransferStage, int)> started = <(TransferStage, int)>[];
    int calls = 0;
    Future<T> time<T>(TransferStage stage, Future<T> Function() work) {
      started.add((stage, calls++));
      return work();
    }

    await src.sealed(0, time);
    // Chunk 0: lesen + verschlüsseln; Chunk 1 hat schon mit Lesen begonnen.
    expect(started.length, greaterThanOrEqualTo(3));
    expect(started[2].$1, TransferStage.read);
    await src.close();
  });

  test('Quelle kürzer als das Manifest → Fehler beim Abholen, kein unbehandelter Fehler', () async {
    final TestItem item = await TestItem.build(phone, <TestDevice>[mac], data);
    final File file = File('${dir.path}/payload')..writeAsBytesSync(data);
    final ChunkSource src = (await ChunkSource.open(file, item.manifest))!;
    expect(await src.sealed(0, untimed), item.chunks[0]);
    // Datei schrumpft, während Chunk 1 schon vorbereitet wird.
    file.writeAsBytesSync(data.sublist(0, testChunkBytes + 10));
    await expectLater(() async {
      await src.sealed(1, untimed);
      await src.sealed(2, untimed);
    }(), throwsA(isA<FileSystemException>()));
    await src.close();
  });
}
