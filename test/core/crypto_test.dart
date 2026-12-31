// WHAT: Krypto gegen veröffentlichte Testvektoren (RFC 9106, RFC 5869, NIST GCM, RFC 8032).
// WHY: eigene Rundlauf-Tests allein beweisen nicht, dass der Algorithmus der richtige ist.
// Alle erwarteten Werte wurden zusätzlich mit einer zweiten Implementierung (Python `cryptography`, `argon2-cffi`) nachgerechnet.

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/eff_wordlist.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/crypto/wordcode.dart';

Uint8List filled(int length, int value) => Uint8List(length)..fillRange(0, length, value);

void main() {
  group('Argon2id', () {
    test('RFC 9106 §5.3 (mit Secret und AD)', () async {
      final Uint8List tag = await argon2idRaw(
        password: filled(32, 1),
        salt: filled(16, 2),
        secret: filled(8, 3),
        associatedData: filled(12, 4),
        memoryKiB: 32,
        iterations: 3,
        parallelism: 4,
      );
      expect(hexEncode(tag), '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659');
    });

    test('p=1 wie im Projekt (Vergleichswert aus argon2-cffi)', () async {
      final Uint8List tag = await argon2idRaw(
        password: utf8Bytes('correct horse battery staple'),
        salt: utf8Bytes('0123456789abcdef'),
        memoryKiB: 1024,
        iterations: 3,
        parallelism: 1,
      );
      expect(hexEncode(tag), '4ad3b6ea7894ed104f150a1a483bac1d8dbbfd4fd54fbce23c1b696ed2dff09e');
    });

    test('KdfParams lehnt Werte außerhalb der Grenzen ab', () {
      Map<String, Object?> json({int m = 65536, int t = 3, int p = 1, String? salt}) =>
          <String, Object?>{
            'alg': 'argon2id',
            'm': m,
            't': t,
            'p': p,
            'salt': salt ?? b64Encode(filled(16, 7)),
          };
      expect(KdfParams.fromJson(json()).memoryKiB, 65536);
      expect(() => KdfParams.fromJson(json(m: 8)), throwsFormatException);
      expect(
        () => KdfParams.fromJson(json(m: config.argon2MaxMemoryKiB + 1)),
        throwsFormatException,
      );
      expect(() => KdfParams.fromJson(json(t: 1)), throwsFormatException);
      expect(() => KdfParams.fromJson(json(t: 1000)), throwsFormatException);
      expect(() => KdfParams.fromJson(json(p: 0)), throwsFormatException);
      expect(() => KdfParams.fromJson(json(salt: b64Encode(filled(8, 7)))), throwsFormatException);
      expect(() => KdfParams.fromJson(json(salt: '###')), throwsFormatException);
      expect(
        () => KdfParams.fromJson(<String, Object?>{...json(), 'alg': 'pbkdf2'}),
        throwsFormatException,
      );
    });

    test('Rundlauf: toJson → fromJson', () {
      final KdfParams a = KdfParams.fresh();
      final KdfParams b = KdfParams.fromJson(a.toJson());
      expect(b.salt, a.salt);
      expect(b.memoryKiB, config.argon2MemoryKiB);
      expect(b.iterations, config.argon2Iterations);
    });
  });

  group('HKDF-SHA256', () {
    test('RFC 5869 Testfall 1', () async {
      final Uint8List okm = await hkdfSha256(
        keyMaterial: filled(22, 0x0b),
        salt: hexDecode('000102030405060708090a0b0c'),
        info: hexDecode('f0f1f2f3f4f5f6f7f8f9'),
        length: 42,
      );
      expect(
        hexEncode(okm),
        '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865',
      );
    });

    test('RFC 5869 Testfall 3 (ohne Salt und Info)', () async {
      final Uint8List okm = await hkdfSha256(
        keyMaterial: filled(22, 0x0b),
        info: const <int>[],
        length: 42,
      );
      expect(
        hexEncode(okm),
        '8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8',
      );
    });

    test('GroupKeys: je Zweck ein anderer Schlüssel, K_meta wie nachgerechnet', () async {
      final Uint8List master = Uint8List.fromList(List<int>.generate(32, (int i) => i));
      final GroupKeys keys = await GroupKeys.fromMaster(master);
      expect(
        hexEncode(keys.meta),
        'b9a7478b9fec4bc097cb7443e6bbe69573c5750438718c57d3584e0524cd9689',
      );
      expect(keys.check, isNot(keys.meta));
      expect(keys.direct, isNot(keys.meta));
      expect(keys.direct, isNot(keys.check));
    });
  });

  group('AES-256-GCM', () {
    final Uint8List key = hexDecode(
      'feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308',
    );
    final Uint8List nonce = hexDecode('cafebabefacedbaddecaf888');
    final Uint8List plaintext = hexDecode(
      'd9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a72'
      '1c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39',
    );
    final Uint8List aad = hexDecode('feedfacedeadbeeffeedfacedeadbeefabaddad2');
    const String expected =
        'cafebabefacedbaddecaf888'
        '522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa'
        '8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662'
        '76fc6ece0f4e1768cddf8853bb2d551b';

    test('NIST-Testfall 16: Format nonce ‖ ciphertext ‖ tag', () async {
      final Uint8List sealed = await aeadSeal(
        key: key,
        nonce: nonce,
        plaintext: plaintext,
        aad: aad,
      );
      expect(hexEncode(sealed), expected);
      expect(sealed.length, plaintext.length + config.aeadOverheadBytes);
      expect(await aeadOpen(key: key, sealed: sealed, aad: aad), plaintext);
    });

    test('lehnt ab: verändertes Byte, falsche AAD, falscher Schlüssel, zu kurz', () async {
      final Uint8List sealed = hexDecode(expected);
      final Uint8List tampered = Uint8List.fromList(sealed)..[20] ^= 1;
      const Matcher fails = TypeMatcher<AeadException>();
      await expectLater(aeadOpen(key: key, sealed: tampered, aad: aad), throwsA(fails));
      await expectLater(aeadOpen(key: key, sealed: sealed, aad: utf8Bytes('x')), throwsA(fails));
      await expectLater(aeadOpen(key: filled(32, 9), sealed: sealed, aad: aad), throwsA(fails));
      await expectLater(aeadOpen(key: key, sealed: Uint8List(27), aad: aad), throwsA(fails));
    });

    test('leerer Klartext und Zufalls-Nonce', () async {
      final Uint8List a = await aeadSealRandomNonce(key: key, plaintext: const <int>[], aad: aad);
      final Uint8List b = await aeadSealRandomNonce(key: key, plaintext: const <int>[], aad: aad);
      expect(a.length, config.aeadOverheadBytes);
      expect(a, isNot(b));
      expect(await aeadOpen(key: key, sealed: a, aad: aad), isEmpty);
    });
  });

  group('Ed25519', () {
    test('RFC 8032 Test 1 und 3', () async {
      final DeviceKeyPair k1 = await DeviceKeyPair.fromSeed(
        hexDecode('9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60'),
      );
      expect(
        hexEncode(k1.publicKey),
        'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a',
      );
      expect(
        hexEncode(await k1.sign(const <int>[])),
        'e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155'
        '5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b',
      );
      final DeviceKeyPair k3 = await DeviceKeyPair.fromSeed(
        hexDecode('c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7'),
      );
      expect(
        hexEncode(await k3.sign(hexDecode('af82'))),
        '6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac'
        '18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a',
      );
    });

    test('prüft: gültig, andere Nachricht, anderer Schlüssel, falsche Längen', () async {
      final DeviceKeyPair a = await DeviceKeyPair.generate();
      final DeviceKeyPair b = await DeviceKeyPair.generate();
      final Uint8List msg = utf8Bytes('hallo');
      final Uint8List sig = await a.sign(msg);
      Future<bool> check(Uint8List pk, Uint8List m, Uint8List s) =>
          verifySignature(publicKey: pk, message: m, signature: s);
      expect(await check(a.publicKey, msg, sig), isTrue);
      expect(await check(a.publicKey, utf8Bytes('hallO'), sig), isFalse);
      expect(await check(b.publicKey, msg, sig), isFalse);
      expect(await check(a.publicKey, msg, Uint8List(10)), isFalse);
      expect(await check(Uint8List(5), msg, sig), isFalse);
    });
  });

  group('Wortcode', () {
    test('Wortliste: 7776 eindeutige Wörter in der Originalreihenfolge', () {
      expect(effLargeWordlist.length, 7776);
      expect(effLargeWordlist.toSet().length, 7776);
      expect(effLargeWordlist.first, 'abacus');
      expect(effLargeWordlist[1234], 'cone');
      expect(effLargeWordlist.last, 'zoom');
    });

    test('erzeugter Code: 7 Wörter aus der Liste, jedes Mal anders', () {
      final String a = generateGroupCode();
      expect(checkGroupCode(a).isValid, isTrue);
      expect(a.split(' ').length, 7);
      expect(generateGroupCode(), isNot(a));
    });

    test('normalisieren: Groß/Klein, Abstände, Zeilenumbrüche', () {
      expect(normalizeGroupCode('  Abacus\tZOOM \n cone  '), 'abacus zoom cone');
      expect(normalizeGroupCode(''), '');
    });

    test('Formprüfung nennt Anzahl und unbekannte Wörter', () {
      final GroupCodeCheck short = checkGroupCode('abacus zoom');
      expect(short.isValid, isFalse);
      expect(short.wordCount, 2);
      final GroupCodeCheck typo = checkGroupCode('abacus zoom cone abacus zoomx cone t-shirt');
      expect(typo.wordCount, 7);
      expect(typo.unknownPositions, <int>[5]);
      expect(typo.isValid, isFalse);
      expect(checkGroupCode('').wordCount, 0);
    });

    test('Prüfcode: 4 Wörter, Vergleichswert unabhängig nachgerechnet', () {
      final Uint8List publicKey = hexDecode(
        'd75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a',
      );
      expect(verificationCode(publicKey), 'causing pushover exorcism footwork');
    });
  });

  group('Bytes', () {
    test('hex, IDs, u32be, Vergleich', () {
      expect(hexEncode(<int>[0, 15, 255]), '000fff');
      expect(hexDecode('000FfF'), <int>[0, 15, 255]);
      expect(() => hexDecode('abc'), throwsFormatException);
      expect(() => hexDecode('zz'), throwsFormatException);
      final String id = randomId();
      expect(isValidId(id), isTrue);
      expect(isValidId(id.toUpperCase()), id == id.toUpperCase());
      expect(isValidId('../$id'), isFalse);
      expect(isValidId('${id}0'), isFalse);
      expect(u32be(0x01020304), <int>[1, 2, 3, 4]);
      expect(() => u32be(-1), throwsRangeError);
      expect(constantTimeEquals(<int>[1, 2], <int>[1, 2]), isTrue);
      expect(constantTimeEquals(<int>[1, 2], <int>[1, 3]), isFalse);
      expect(constantTimeEquals(<int>[1, 2], <int>[1]), isFalse);
    });
  });

  group('AES-GCM austauschen (PLAN R5)', () {
    tearDown(resetAeadCipher);

    final Uint8List key = Uint8List.fromList(List<int>.generate(32, (int i) => 7 * i & 0xff));
    final Uint8List nonce = Uint8List.fromList(List<int>.generate(12, (int i) => i));
    Future<Uint8List> probe() =>
        aeadSeal(key: key, nonce: nonce, plaintext: <int>[1, 2, 3], aad: <int>[9]);

    test('eine gleichwertige Implementierung wird übernommen; das Format bleibt', () async {
      final Uint8List before = await probe();
      final _CountingAesGcm other = _CountingAesGcm(flip: false);
      await useAeadCipher(other);
      final int afterCheck = other.encryptions;
      expect(await probe(), before);
      expect(other.encryptions, afterCheck + 1);
    });

    test('eine abweichende Implementierung wird abgelehnt; es bleibt bei reinem Dart', () async {
      final Uint8List before = await probe();
      final _CountingAesGcm broken = _CountingAesGcm(flip: true);
      await expectLater(useAeadCipher(broken), throwsStateError);
      final int afterCheck = broken.encryptions;
      expect(await probe(), before);
      expect(broken.encryptions, afterCheck);
    });
  });
}

/// Rechnet wie reines Dart, zählt mit – und verfälscht auf Wunsch ein Byte.
class _CountingAesGcm extends AesGcm {
  _CountingAesGcm({required this.flip}) : super.constructor();

  final bool flip;
  int encryptions = 0;

  @override
  int get nonceLength => dartAeadCipher.nonceLength;

  @override
  int get secretKeyLength => dartAeadCipher.secretKeyLength;

  @override
  Future<SecretBox> encrypt(
    List<int> clearText, {
    required SecretKey secretKey,
    List<int>? nonce,
    List<int> aad = const <int>[],
    Uint8List? possibleBuffer,
  }) async {
    encryptions++;
    final SecretBox box = await dartAeadCipher.encrypt(
      clearText,
      secretKey: secretKey,
      nonce: nonce,
      aad: aad,
    );
    final Uint8List cipherText = Uint8List.fromList(box.cipherText);
    if (flip) {
      cipherText[0] ^= 1;
    }
    return SecretBox(cipherText, nonce: box.nonce, mac: box.mac);
  }

  @override
  Future<List<int>> decrypt(
    SecretBox secretBox, {
    required SecretKey secretKey,
    List<int> aad = const <int>[],
    Uint8List? possibleBuffer,
  }) => dartAeadCipher.decrypt(secretBox, secretKey: secretKey, aad: aad);
}
