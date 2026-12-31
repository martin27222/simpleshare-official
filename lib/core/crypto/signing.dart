// WHAT: Ed25519-Geräteschlüssel: signieren und prüfen (PLAN D3).
// WHY: der Gruppenschlüssel beweist nur „gehört zur Gruppe"; die Signatur beweist, WELCHES Gerät.

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:simpleshare/core/crypto/bytes.dart';

const int signingSeedBytes = 32;
const int signingPublicKeyBytes = 32;
const int signatureBytes = 64;

/// WHY ausdrücklich reines Dart: siehe `kdf.dart` (global registrierte Krypto bleibt außen vor).
final Ed25519 _ed25519 = DartEd25519(sha512: const DartSha512());

class DeviceKeyPair {
  DeviceKeyPair._(this._keyPair, this.seed, this.publicKey);

  final SimpleKeyPair _keyPair;

  /// Privater Teil.  Nur im Secure Storage ablegen, nie loggen.
  final Uint8List seed;
  final Uint8List publicKey;

  static Future<DeviceKeyPair> generate() => fromSeed(randomBytes(signingSeedBytes));

  static Future<DeviceKeyPair> fromSeed(Uint8List seed) async {
    if (seed.length != signingSeedBytes) {
      throw ArgumentError.value(seed.length, 'seed', 'muss 32 Byte lang sein');
    }
    final SimpleKeyPair keyPair = await _ed25519.newKeyPairFromSeed(seed);
    final SimplePublicKey publicKey = await keyPair.extractPublicKey();
    return DeviceKeyPair._(keyPair, seed, Uint8List.fromList(publicKey.bytes));
  }

  Future<Uint8List> sign(List<int> message) async {
    final Signature signature = await _ed25519.sign(message, keyPair: _keyPair);
    return Uint8List.fromList(signature.bytes);
  }
}

/// `false` bei falscher Signatur UND bei formal ungültigen Eingaben (falsche Länge).
/// WHY kein Wurf: Signaturen kommen von außen; „ungültig" ist ein normales Ergebnis.
Future<bool> verifySignature({
  required Uint8List publicKey,
  required List<int> message,
  required Uint8List signature,
}) async {
  if (publicKey.length != signingPublicKeyBytes || signature.length != signatureBytes) {
    return false;
  }
  return _ed25519.verify(
    message,
    signature: Signature(
      signature,
      publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
    ),
  );
}
