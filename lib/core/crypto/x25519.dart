// WHAT: Einmal-Schlüssel X25519 für die Kopplung mit Freunden (PROTOCOL_FREUNDE.md).
// WHY: ausdrücklich reines Dart: siehe `kdf.dart` (global registrierte Krypto bleibt außen vor).

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:simpleshare/core/crypto/bytes.dart';

const int x25519KeyBytes = 32;

const DartX25519 _x25519 = DartX25519();

/// Schlüsselpaar für genau einen Kopplungsversuch; der private Teil verlässt das Objekt nie.
class EphemeralKey {
  EphemeralKey._(this._keyPair, this.publicKey);

  final SimpleKeyPair _keyPair;
  final Uint8List publicKey;

  static Future<EphemeralKey> generate() async {
    final SimpleKeyPair keyPair = await _x25519.newKeyPairFromSeed(randomBytes(x25519KeyBytes));
    final SimplePublicKey publicKey = await keyPair.extractPublicKey();
    return EphemeralKey._(keyPair, Uint8List.fromList(publicKey.bytes));
  }

  /// Gemeinsames Geheimnis mit [remote].  Wirft [FormatException] bei falscher Länge oder einem
  /// Punkt kleiner Ordnung (Ergebnis nur Nullen).
  /// WHY prüfen: mit so einem Punkt kennt ein Angreifer das Geheimnis, ohne den Schlüssel zu kennen.
  Future<Uint8List> agree(Uint8List remote) async {
    if (remote.length != x25519KeyBytes) {
      throw const FormatException('X25519: Schlüssel hat falsche Länge');
    }
    final SecretKey shared = await _x25519.sharedSecretKey(
      keyPair: _keyPair,
      remotePublicKey: SimplePublicKey(remote, type: KeyPairType.x25519),
    );
    final Uint8List bytes = Uint8List.fromList(await shared.extractBytes());
    if (bytes.every((int b) => b == 0)) {
      throw const FormatException('X25519: Punkt kleiner Ordnung');
    }
    return bytes;
  }
}
