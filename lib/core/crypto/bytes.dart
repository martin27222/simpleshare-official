// WHAT: Kleine Byte-Helfer (Zufall, hex, base64, Vergleich) für Krypto und Protokoll.
// WHY: eine Stelle für Kodierungen, damit IDs und Binärfelder überall gleich aussehen.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

final Random _secureRandom = Random.secure();

Uint8List randomBytes(int length) {
  final Uint8List out = Uint8List(length);
  for (int i = 0; i < length; i++) {
    out[i] = _secureRandom.nextInt(256);
  }
  return out;
}

/// Gleichverteilte Zufallszahl in [0, max) aus dem sicheren Zufallsgenerator.
int secureRandomInt(int max) => _secureRandom.nextInt(max);

/// IDs: 16 Zufallsbytes, hex (PROTOCOL §1).
String randomId() => hexEncode(randomBytes(16));

final RegExp _idPattern = RegExp(r'^[0-9a-f]{32}$');

bool isValidId(String value) => _idPattern.hasMatch(value);

const String _hexDigits = '0123456789abcdef';

String hexEncode(List<int> bytes) {
  final StringBuffer sb = StringBuffer();
  for (final int b in bytes) {
    sb
      ..write(_hexDigits[(b >> 4) & 0xf])
      ..write(_hexDigits[b & 0xf]);
  }
  return sb.toString();
}

Uint8List hexDecode(String hex) {
  if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) {
    throw const FormatException('Kein gültiger Hex-Text');
  }
  final Uint8List out = Uint8List(hex.length ~/ 2);
  for (int i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(2 * i, 2 * i + 2), radix: 16);
  }
  return out;
}

String b64Encode(List<int> bytes) => base64.encode(bytes);

/// Wirft [FormatException] bei ungültigem base64.
Uint8List b64Decode(String text) => base64.decode(text);

Uint8List utf8Bytes(String text) => Uint8List.fromList(utf8.encode(text));

Uint8List u32be(int value) {
  if (value < 0 || value > 0xffffffff) {
    throw RangeError.range(value, 0, 0xffffffff, 'value');
  }
  return Uint8List(4)..buffer.asByteData().setUint32(0, value);
}

Uint8List concatBytes(List<List<int>> parts) {
  final BytesBuilder builder = BytesBuilder(copy: false);
  parts.forEach(builder.add);
  return builder.toBytes();
}

/// Vergleich ohne frühen Abbruch.  WHY: Laufzeit verrät nicht, ab wo Werte abweichen.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  int diff = 0;
  for (int i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
