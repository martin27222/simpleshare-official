// WHAT: 7-Wort-Gruppen-Code (PLAN D2) und 4-Wort-Prüfcode eines Geräts (PLAN D3).
// WHY: Wörter: lassen sich tippen und vorlesen; QR bräuchte eine Kamera.

import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hash;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/eff_wordlist.dart';

final Set<String> _wordSet = effLargeWordlist.toSet();

/// Neuer Code: 7 gleichverteilte Wörter ≈ 90 Bit.
String generateGroupCode() => List<String>.generate(
  config.groupCodeWords,
  (_) => effLargeWordlist[secureRandomInt(effLargeWordlist.length)],
).join(' ');

/// Klein, ein Leerzeichen zwischen den Wörtern (PROTOCOL §2).
/// WHY: Tippfehler in Groß/Klein oder Abständen dürfen den Schlüssel nicht ändern.
String normalizeGroupCode(String input) =>
    input.toLowerCase().split(RegExp(r'\s+')).where((String w) => w.isNotEmpty).join(' ');

/// Ergebnis der Formprüfung eines eingegebenen Codes (vor der teuren Ableitung).
class GroupCodeCheck {
  const GroupCodeCheck({required this.wordCount, required this.unknownPositions});

  final int wordCount;

  /// Positionen (ab 1) der Wörter, die nicht in der Liste stehen.
  final List<int> unknownPositions;

  bool get isValid => wordCount == config.groupCodeWords && unknownPositions.isEmpty;
}

GroupCodeCheck checkGroupCode(String normalizedCode) {
  final List<String> words = normalizedCode.isEmpty ? <String>[] : normalizedCode.split(' ');
  return GroupCodeCheck(
    wordCount: words.length,
    unknownPositions: <int>[
      for (final (int i, String word) in words.indexed)
        if (!_wordSet.contains(word)) i + 1,
    ],
  );
}

/// Prüfcode: 4 Wörter aus SHA-256(publicKey) (PROTOCOL §2).
/// Wird beim Zulassen auf beiden Geräten angezeigt und verglichen.
String verificationCode(Uint8List publicKey) => checkWords(hash.sha256.convert(publicKey).bytes);

/// 4 Prüfwörter aus einem Hash (≥ 8 Byte): Wort k = Wordlist[u16be(Byte 2k, 2k+1) mod 7776].
/// WHY eine Funktion: Prüfcode Gerät und Kopplung mit Freunden (PROTOCOL §2, PROTOCOL_FREUNDE.md) zeigen dieselbe Form.
String checkWords(List<int> digest) {
  return List<String>.generate(config.verificationCodeWords, (int k) {
    final int value = (digest[2 * k] << 8) | digest[2 * k + 1];
    return effLargeWordlist[value % effLargeWordlist.length];
  }).join(' ');
}
