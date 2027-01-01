// WHAT: Protokoll: kanonisches JSON, Hüllen, Chunks, Modelle, Pfade, Dateinamen.
// WHY: hier entscheidet sich, ob ein Angreifer mit Server- oder Gruppenzugang etwas fälschen kann.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/filename.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';

const String idA = '000102030405060708090a0b0c0d0e0f';
const String idB = 'f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff';
const String idC = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

Uint8List filled(int length, int value) => Uint8List(length)..fillRange(0, length, value);

Map<String, Object?> manifestJson({int size = 20, int chunkSize = 8, int? chunkCount}) =>
    <String, Object?>{
      'v': 1,
      'itemId': idA,
      'sender': idB,
      'recipients': <String>[idC],
      'createdAt': 1700000000000,
      'kind': 'file',
      'clipboard': false,
      'ttlSec': null,
      'batchId': null,
      'name': 'foto.jpg',
      'mime': 'image/jpeg',
      'size': size,
      'sha256': b64Encode(filled(32, 1)),
      'chunkSize': chunkSize,
      'chunkCount': chunkCount ?? Manifest.chunkCountFor(size, chunkSize),
      'dek': b64Encode(filled(32, 2)),
    };

void main() {
  final Uint8List key = filled(32, 5);

  group('Kanonisches JSON', () {
    test('Schlüssel sortiert, verschachtelt, ohne Leerzeichen', () {
      final Uint8List bytes = canonicalJson(<String, Object?>{
        'b': 1,
        'a': <String, Object?>{'z': null, 'y': true},
        'c': <Object?>[
          <String, Object?>{'k2': 'ü', 'k1': 'x"y'},
        ],
      });
      expect(utf8.decode(bytes), r'{"a":{"y":true,"z":null},"b":1,"c":[{"k1":"x\"y","k2":"ü"}]}');
    });

    test('gleicher Inhalt, andere Reihenfolge → gleiche Bytes', () {
      expect(
        canonicalJson(<String, Object?>{'x': 1, 'y': 2}),
        canonicalJson(<String, Object?>{'y': 2, 'x': 1}),
      );
    });

    test('Kommazahlen sind verboten (nicht eindeutig darstellbar)', () {
      expect(() => canonicalJson(<String, Object?>{'x': 1.5}), throwsFormatException);
    });
  });

  group('Signierte Hülle', () {
    late DeviceKeyPair signer;
    late DeviceKeyPair other;
    final Map<String, Object?> body = <String, Object?>{'itemId': idA, 'n': 7};

    setUp(() async {
      signer = await DeviceKeyPair.generate();
      other = await DeviceKeyPair.generate();
    });

    test('Rundlauf und Signaturprüfung', () async {
      final Uint8List sealed = await sealSigned(
        key: key,
        aad: Aad.manifest(idA),
        body: body,
        signer: signer,
      );
      final SignedEnvelope env = await openSigned(key: key, aad: Aad.manifest(idA), sealed: sealed);
      expect(env.body, body);
      expect(await env.isSignedBy(signer.publicKey), isTrue);
      expect(await env.isSignedBy(other.publicKey), isFalse);
    });

    test('an anderer Stelle (andere ID oder anderer Typ) nicht lesbar', () async {
      final Uint8List sealed = await sealSigned(
        key: key,
        aad: Aad.manifest(idA),
        body: body,
        signer: signer,
      );
      for (final Uint8List wrongAad in <Uint8List>[Aad.manifest(idB), Aad.ack(idA, idB)]) {
        await expectLater(
          openSigned(key: key, aad: wrongAad, sealed: sealed),
          throwsA(
            isA<CodecException>().having(
              (CodecException e) => e.failure,
              'failure',
              CodecFailure.undecryptable,
            ),
          ),
        );
      }
    });

    test('falscher Gruppenschlüssel → undecryptable', () async {
      final Uint8List sealed = await sealSigned(
        key: key,
        aad: Aad.manifest(idA),
        body: body,
        signer: signer,
      );
      await expectLater(
        openSigned(key: filled(32, 6), aad: Aad.manifest(idA), sealed: sealed),
        throwsA(isA<CodecException>()),
      );
    });

    test('entschlüsselbar, aber keine Hülle → malformed', () async {
      Future<void> expectMalformed(List<int> plaintext) async {
        final Uint8List sealed = await aeadSealRandomNonce(
          key: key,
          plaintext: plaintext,
          aad: Aad.manifest(idA),
        );
        await expectLater(
          openSigned(key: key, aad: Aad.manifest(idA), sealed: sealed),
          throwsA(
            isA<CodecException>().having(
              (CodecException e) => e.failure,
              'failure',
              CodecFailure.malformed,
            ),
          ),
        );
      }

      await expectMalformed(utf8.encode('[1,2]'));
      await expectMalformed(utf8.encode('{"body":{}}'));
      await expectMalformed(utf8.encode('{"body":{},"sig":"###"}'));
      await expectMalformed(utf8.encode('{"body":"x","sig":"AAAA"}'));
      await expectMalformed(<int>[0xff, 0xfe]);
    });
  });

  group('Chunks', () {
    final Uint8List dek = filled(32, 3);
    final Uint8List plain = utf8Bytes('chunk-inhalt');

    Future<Uint8List> seal({int index = 1, bool isLast = false, String itemId = idA}) =>
        sealChunk(dek: dek, itemId: itemId, index: index, isLast: isLast, plaintext: plain);

    test('gleiche Eingabe → gleiche Bytes (Wegwechsel und Fortsetzen möglich)', () async {
      final Uint8List a = await seal();
      expect(a, await seal());
      expect(a.length, plain.length + config.aeadOverheadBytes);
      expect(a.sublist(0, 12), <int>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]);
      expect(await openChunk(dek: dek, itemId: idA, index: 1, isLast: false, sealed: a), plain);
    });

    test('vertauscht, abgeschnitten oder in fremdem Element → abgelehnt', () async {
      final Uint8List sealed = await seal();
      Future<void> rejected({int index = 1, bool isLast = false, String itemId = idA}) =>
          expectLater(
            openChunk(dek: dek, itemId: itemId, index: index, isLast: isLast, sealed: sealed),
            throwsA(isA<AeadException>()),
          );
      await rejected(index: 2);
      await rejected(isLast: true);
      await rejected(itemId: idB);
    });
  });

  group('Gruppen-Prüfwert', () {
    test('richtiger Schlüssel ja, falscher nein, Müll nein', () async {
      final Uint8List check = await sealGroupCheck(key);
      expect(await verifyGroupCheck(key, check), isTrue);
      expect(await verifyGroupCheck(filled(32, 6), check), isFalse);
      expect(await verifyGroupCheck(key, Uint8List(3)), isFalse);
    });

    test('GroupFile: Rundlauf und Versionsprüfung', () async {
      final GroupFile file = GroupFile(kdf: KdfParams.fresh(), check: await sealGroupCheck(key));
      final Object? decoded = jsonDecode(jsonEncode(file.toJson()));
      final GroupFile back = GroupFile.fromJson(decoded! as Map<String, Object?>);
      expect(back.check, file.check);
      expect(back.kdf.salt, file.kdf.salt);
      expect(
        () => GroupFile.fromJson(<String, Object?>{...file.toJson(), 'v': 2}),
        throwsFormatException,
      );
    });
  });

  group('Manifest', () {
    test('Rundlauf über JSON', () {
      final Manifest m = Manifest.fromJson(manifestJson());
      final Object? decoded = jsonDecode(utf8.decode(canonicalJson(m.toJson())));
      final Manifest back = Manifest.fromJson(decoded! as Map<String, Object?>);
      expect(back.toJson(), m.toJson());
      expect(back.createdAt.isUtc, isTrue);
      expect(back.isTargeted, isTrue);
    });

    test('Chunk-Rechnung: leer, genau passend, mit Rest', () {
      expect(Manifest.chunkCountFor(0, 8), 1);
      expect(Manifest.chunkCountFor(8, 8), 1);
      expect(Manifest.chunkCountFor(9, 8), 2);
      final Manifest m = Manifest.fromJson(manifestJson());
      expect(m.chunkCount, 3);
      expect(<int>[for (int i = 0; i < 3; i++) m.plainChunkLength(i)], <int>[8, 8, 4]);
      expect(Manifest.fromJson(manifestJson(size: 0)).plainChunkLength(0), 0);
      expect(() => m.plainChunkLength(3), throwsRangeError);
    });

    test('lehnt ungültige Felder ab', () {
      void bad(Map<String, Object?> change) => expect(
        () => Manifest.fromJson(<String, Object?>{...manifestJson(), ...change}),
        throwsFormatException,
        reason: '$change',
      );
      bad(<String, Object?>{'v': 2});
      bad(<String, Object?>{'itemId': '../etc'});
      bad(<String, Object?>{'sender': 'x'});
      bad(<String, Object?>{'recipients': <String>[]});
      bad(<String, Object?>{
        'recipients': <String>[idC, idC],
      });
      bad(<String, Object?>{
        'recipients': <Object?>[1],
      });
      bad(<String, Object?>{'recipients': 'alle'});
      bad(<String, Object?>{'createdAt': -1});
      bad(<String, Object?>{'createdAt': '2026'});
      bad(<String, Object?>{'kind': 'virus'});
      bad(<String, Object?>{'clipboard': 'ja'});
      bad(<String, Object?>{'ttlSec': 0});
      bad(<String, Object?>{'batchId': 'x'});
      bad(<String, Object?>{'name': 'a' * 300});
      bad(<String, Object?>{'size': -1});
      bad(<String, Object?>{'size': config.maxItemBytes + 1});
      bad(<String, Object?>{'chunkSize': 0});
      bad(<String, Object?>{'chunkSize': config.chunkBytes + 1});
      bad(<String, Object?>{'chunkCount': 99});
      bad(<String, Object?>{'sha256': b64Encode(filled(31, 1))});
      bad(<String, Object?>{'dek': '###'});
      expect(
        () => Manifest.fromJson(<String, Object?>{...manifestJson()}..remove('dek')),
        throwsFormatException,
      );
    });
  });

  group('DeviceRecord und Ack', () {
    Map<String, Object?> recordJson() => <String, Object?>{
      'id': idA,
      'name': 'Mac',
      'platform': 'macos',
      'publicKey': b64Encode(filled(32, 4)),
      'createdAt': 1700000000000,
      'approvedBy': null,
      'approvalSig': null,
    };

    test('Rundlauf und Zulassung', () {
      final DeviceRecord r = DeviceRecord.fromJson(recordJson());
      expect(r.approvedBy, isNull);
      final DeviceRecord approved = r.withApproval(approvedBy: idB, approvalSig: filled(64, 9));
      final DeviceRecord back = DeviceRecord.fromJson(approved.toJson());
      expect(back.approvedBy, idB);
      expect(back.approvalSig, filled(64, 9));
    });

    test('lehnt ungültige Felder ab', () {
      void bad(Map<String, Object?> change) => expect(
        () => DeviceRecord.fromJson(<String, Object?>{...recordJson(), ...change}),
        throwsFormatException,
        reason: '$change',
      );
      bad(<String, Object?>{'id': 'x'});
      bad(<String, Object?>{'name': ''});
      bad(<String, Object?>{'name': 'n' * 65});
      bad(<String, Object?>{'platform': 'ios'});
      bad(<String, Object?>{'publicKey': b64Encode(filled(31, 4))});
      bad(<String, Object?>{'approvedBy': idB});
      bad(<String, Object?>{'approvalSig': b64Encode(filled(64, 1))});
      bad(<String, Object?>{'approvedBy': idB, 'approvalSig': b64Encode(filled(10, 1))});
      bad(<String, Object?>{'approvedBy': 'x', 'approvalSig': b64Encode(filled(64, 1))});
    });

    test('Ack: Rundlauf und Prüfung', () {
      final Ack ack = Ack(
        itemId: idA,
        deviceId: idB,
        receivedAt: DateTime.fromMillisecondsSinceEpoch(5, isUtc: true),
        declined: false,
      );
      expect(Ack.fromJson(ack.toJson()).receivedAt, ack.receivedAt);
      // Normale Bestätigung bleibt wie vor den Absagen (ältere Versionen lesen sie gleich).
      expect(ack.toJson().containsKey('declined'), isFalse);
      expect(Ack.fromJson(ack.toJson()).declined, isFalse);
      final Ack decline = Ack(
        itemId: idA,
        deviceId: idB,
        receivedAt: ack.receivedAt,
        declined: true,
      );
      expect(Ack.fromJson(decline.toJson()).declined, isTrue);
      expect(
        () => Ack.fromJson(<String, Object?>{...ack.toJson(), 'deviceId': 'x'}),
        throwsFormatException,
      );
    });

    test('Zulassungs-Nachricht hängt an ID und Schlüssel', () {
      final Uint8List base = approvalMessage(idA, filled(32, 4));
      expect(base, isNot(approvalMessage(idB, filled(32, 4))));
      expect(base, isNot(approvalMessage(idA, filled(32, 5))));
    });
  });

  group('Server-Pfade', () {
    test('Pfade wie in PROTOCOL §1', () {
      expect(ServerPaths.groupFile, 'SimpleShare/v1/group.json');
      expect(ServerPaths.deviceFile(idA), 'SimpleShare/v1/devices/$idA.bin');
      expect(ServerPaths.chunkFile(idA, 7), 'SimpleShare/v1/items/$idA/chunk-00007.bin');
      expect(ServerPaths.manifestFile(idA), 'SimpleShare/v1/items/$idA/manifest.bin');
      expect(ServerPaths.ackFile(idA, idB), 'SimpleShare/v1/items/$idA/ack-$idB.bin');
      expect(ServerPaths.setupDirs, <String>[
        'SimpleShare',
        'SimpleShare/v1',
        'SimpleShare/v1/devices',
        'SimpleShare/v1/items',
        'SimpleShare/v1/presence',
      ]);
      expect(ServerPaths.presenceFile(idA), 'SimpleShare/v1/presence/$idA.bin');
    });

    test('ungültige ID kann nie Teil eines Pfads werden', () {
      expect(() => ServerPaths.itemDir('../x'), throwsArgumentError);
      expect(() => ServerPaths.deviceFile('a/b'), throwsArgumentError);
      expect(() => ServerPaths.ackFile(idA, ''), throwsArgumentError);
      expect(() => ServerPaths.chunkName(-1), throwsRangeError);
    });

    test('Namen zurücklesen; Fremdes wird nicht erkannt', () {
      expect(ServerPaths.chunkIndexOf('chunk-00012.bin'), 12);
      expect(ServerPaths.chunkIndexOf('chunk-12.bin'), isNull);
      expect(ServerPaths.chunkIndexOf('manifest.bin'), isNull);
      expect(ServerPaths.ackDeviceOf('ack-$idB.bin'), idB);
      expect(ServerPaths.ackDeviceOf('ack-xyz.bin'), isNull);
      expect(ServerPaths.deviceIdOf('$idA.bin'), idA);
      expect(ServerPaths.deviceIdOf('$idA.tmp'), isNull);
    });
  });

  group('Dateinamen bereinigen', () {
    test('Pfadanteile fallen weg', () {
      expect(sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(sanitizeFileName(r'C:\Users\x\foto.jpg'), 'foto.jpg');
      expect(sanitizeFileName('/abs/pfad/'), fallbackFileName);
      expect(sanitizeFileName('..'), fallbackFileName);
      expect(sanitizeFileName(''), fallbackFileName);
    });

    test('unzulässige und unsichtbare Zeichen', () {
      expect(sanitizeFileName('a<b>c:d"e|f?g*.txt'), 'a_b_c_d_e_f_g_.txt');
      expect(sanitizeFileName('zeile\numbruch\x00.txt'), 'zeile_umbruch_.txt');
      expect(sanitizeFileName('foto\u202Egpj.exe'), 'fotogpj.exe');
      expect(sanitizeFileName('.bashrc'), '_bashrc');
      expect(sanitizeFileName('...versteckt'), '_versteckt');
      expect(sanitizeFileName('name. . '), 'name');
      expect(sanitizeFileName('  Urlaub 2026.jpg '), 'Urlaub 2026.jpg');
    });

    test('Gerätenamen von Windows bekommen „_" davor', () {
      expect(sanitizeFileName('CON'), '_CON');
      expect(sanitizeFileName('nul.txt'), '_nul.txt');
      expect(sanitizeFileName('Com1 .log'), '_Com1 .log');
      expect(sanitizeFileName('lpt³.tar.gz'), '_lpt³.tar.gz');
      expect(sanitizeFileName(r'CONOUT$'), r'_CONOUT$');
      expect(sanitizeFileName('console.txt'), 'console.txt');
      expect(sanitizeFileName('com10.txt'), 'com10.txt');
      expect(sanitizeFileName('aux_daten.csv'), 'aux_daten.csv');
    });

    test('lange Namen: höchstens 200 Bytes, Endung bleibt', () {
      final String long = sanitizeFileName('${'ä' * 300}.jpeg');
      expect(utf8.encode(long).length, lessThanOrEqualTo(200));
      expect(long.endsWith('.jpeg'), isTrue);
      final String noExt = sanitizeFileName('x' * 500);
      expect(noExt.length, 200);
    });
  });
}
