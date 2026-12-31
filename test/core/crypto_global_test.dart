// WHAT: Der Kern rechnet immer selbst – egal, welche Krypto global registriert ist.
// WHY: eigene Datei: auf Android registriert sich `cryptography_flutter` beim Start global; dort scheiterte HKDF dann mit „Empty key".
// Die Sperre unten muss stehen, BEVOR der Kern seine Algorithmen zum ersten Mal anlegt – das geht nur in einem frischen Testprozess.

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/aead.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/crypto/signing.dart';

import '../support/harness.dart';

/// Jede Anfrage an die global registrierte Krypto scheitert.
class _Forbidden implements Cryptography {
  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw StateError('Kern fragt die globale Krypto: ${invocation.memberName}');
}

void main() {
  setUpAll(() => Cryptography.instance = _Forbidden());

  test('Ableiten, Verschlüsseln und Signieren kommen ohne globale Krypto aus', () async {
    final KdfParams params = fastKdf();
    final Uint8List master = await deriveMaster('abacus zoom cone abacus zoom cone abacus', params);
    final GroupKeys keys = await GroupKeys.fromMaster(master);

    final Uint8List sealed = await aeadSealRandomNonce(
      key: keys.meta,
      plaintext: utf8Bytes('hallo'),
      aad: utf8Bytes('aad'),
    );
    expect(
      await aeadOpen(key: keys.meta, sealed: sealed, aad: utf8Bytes('aad')),
      utf8Bytes('hallo'),
    );

    final DeviceKeyPair pair = await DeviceKeyPair.generate();
    final Uint8List signature = await pair.sign(utf8Bytes('nachricht'));
    expect(
      await verifySignature(
        publicKey: pair.publicKey,
        message: utf8Bytes('nachricht'),
        signature: signature,
      ),
      isTrue,
    );
  });
}
