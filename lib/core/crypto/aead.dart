// WHAT: AES-256-GCM.  Gespeichertes Format: nonce(12) ‖ ciphertext ‖ tag(16) (PROTOCOL §3).
// WHY: ein Modul: jede Verschlüsselung im Projekt läuft über genau diese zwei Funktionen.
// Die Implementierung dahinter ist austauschbar (PLAN R5: Krypto des Betriebssystems auf Android/macOS); das Format bleibt dasselbe und wird beim Austausch geprüft.

import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:cryptography/dart.dart';
import 'package:simpleshare/core/crypto/bytes.dart';

const int aeadNonceBytes = 12;
const int aeadTagBytes = 16;
const int aeadKeyBytes = 32;

/// Entschlüsseln gescheitert: falscher Schlüssel, falsche AAD oder veränderte Daten.
class AeadException implements Exception {
  const AeadException(this.message);

  final String message;

  @override
  String toString() => 'AeadException: $message';
}

/// Reines Dart: Bezugsgröße für jede andere Implementierung und Standard (Linux, Tests).
/// WHY `DartAesGcm` ausdrücklich: `AesGcm.with256bits` liefert, was global registriert ist –
/// auf Android wäre die Bezugsgröße dann selbst die Krypto des Systems.
final AesGcm dartAeadCipher = DartAesGcm.with256bits(nonceLength: aeadNonceBytes);

AesGcm _cipher = dartAeadCipher;

/// Länge der Probe.  WHY > 2000: darunter rechnet `cryptography_flutter` selbst in Dart –
/// die Probe würde die Plattform gar nicht erreichen.
const int _probeBytes = 4096;

/// Stellt auf [candidate] um – aber nur, wenn er dasselbe Format liefert wie reines Dart und
/// dessen Ausgabe öffnen kann.  Sonst [StateError]; es bleibt bei der bisherigen Implementierung.
/// Einmal beim Start aufrufen, bevor etwas ver- oder entschlüsselt wird.
Future<void> useAeadCipher(AesGcm candidate) async {
  final SecretKey key = SecretKey(
    Uint8List.fromList(List<int>.generate(aeadKeyBytes, (int i) => i)),
  );
  final List<int> nonce = List<int>.generate(aeadNonceBytes, (int i) => 0xa0 + i);
  final List<int> plain = List<int>.generate(_probeBytes, (int i) => i & 0xff);
  const List<int> aad = <int>[1, 2, 3];
  final SecretBox expected = await dartAeadCipher.encrypt(
    plain,
    secretKey: key,
    nonce: nonce,
    aad: aad,
  );
  final SecretBox actual = await candidate.encrypt(plain, secretKey: key, nonce: nonce, aad: aad);
  final List<int> reopened = await candidate.decrypt(expected, secretKey: key, aad: aad);
  final bool same =
      constantTimeEquals(actual.cipherText, expected.cipherText) &&
      constantTimeEquals(actual.mac.bytes, expected.mac.bytes) &&
      constantTimeEquals(actual.nonce, nonce) &&
      constantTimeEquals(reopened, plain);
  if (!same) {
    throw StateError('AES-GCM der Plattform weicht von der Bezugsgröße ab');
  }
  _cipher = candidate;
}

/// Nur für Tests: zurück auf reines Dart.
void resetAeadCipher() => _cipher = dartAeadCipher;

void _checkKey(Uint8List key) {
  if (key.length != aeadKeyBytes) {
    throw ArgumentError.value(key.length, 'key', 'muss 32 Byte lang sein');
  }
}

/// [nonce] darf je Schlüssel nur EINMAL vorkommen.
Future<Uint8List> aeadSeal({
  required Uint8List key,
  required Uint8List nonce,
  required List<int> plaintext,
  required List<int> aad,
}) async {
  _checkKey(key);
  if (nonce.length != aeadNonceBytes) {
    throw ArgumentError.value(nonce.length, 'nonce', 'muss 12 Byte lang sein');
  }
  final SecretBox box = await _cipher.encrypt(
    plaintext,
    secretKey: SecretKey(key),
    nonce: nonce,
    aad: aad,
  );
  return concatBytes(<List<int>>[box.nonce, box.cipherText, box.mac.bytes]);
}

/// Mit zufälliger Nonce (für alles, was unter einem langlebigen Schlüssel liegt).
Future<Uint8List> aeadSealRandomNonce({
  required Uint8List key,
  required List<int> plaintext,
  required List<int> aad,
}) => aeadSeal(key: key, nonce: randomBytes(aeadNonceBytes), plaintext: plaintext, aad: aad);

/// Wirft [AeadException], wenn Schlüssel, AAD oder Daten nicht passen.
Future<Uint8List> aeadOpen({
  required Uint8List key,
  required Uint8List sealed,
  required List<int> aad,
}) async {
  _checkKey(key);
  if (sealed.length < aeadNonceBytes + aeadTagBytes) {
    throw const AeadException('Daten zu kurz');
  }
  final int tagStart = sealed.length - aeadTagBytes;
  final SecretBox box = SecretBox(
    Uint8List.sublistView(sealed, aeadNonceBytes, tagStart),
    nonce: Uint8List.sublistView(sealed, 0, aeadNonceBytes),
    mac: Mac(Uint8List.sublistView(sealed, tagStart)),
  );
  try {
    return Uint8List.fromList(await _cipher.decrypt(box, secretKey: SecretKey(key), aad: aad));
  } on SecretBoxAuthenticationError {
    throw const AeadException('Echtheitsprüfung fehlgeschlagen');
  }
}
