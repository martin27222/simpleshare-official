// WHAT: Strenge Lese-Helfer für JSON aus fremder Hand (Server, andere Geräte, Zustandsdateien).
// WHY: werfen FormatException, statt still Standardwerte zu setzen (fail fast).

import 'dart:typed_data';

import 'package:simpleshare/core/crypto/bytes.dart';

T readField<T extends Object>(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value is T) {
    return value;
  }
  throw FormatException('Feld "$key" fehlt oder hat den falschen Typ');
}

T? readOptional<T extends Object>(Map<String, Object?> json, String key) {
  final Object? value = json[key];
  if (value == null || value is T) {
    return value as T?;
  }
  throw FormatException('Feld "$key" hat den falschen Typ');
}

String readId(Map<String, Object?> json, String key) => checkId(readField<String>(json, key), key);

String checkId(String value, String key) {
  if (!isValidId(value)) {
    throw FormatException('Feld "$key" ist keine gültige ID');
  }
  return value;
}

Uint8List readBytes(Map<String, Object?> json, String key, int length) {
  final Uint8List bytes = b64Decode(readField<String>(json, key));
  if (bytes.length != length) {
    throw FormatException('Feld "$key" hat die falsche Länge');
  }
  return bytes;
}

DateTime readTime(Map<String, Object?> json, String key) {
  final int ms = readField<int>(json, key);
  if (ms < 0) {
    throw FormatException('Feld "$key" ist negativ');
  }
  return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
}

T readEnum<T extends Enum>(Map<String, Object?> json, String key, List<T> values) {
  final String name = readField<String>(json, key);
  return values.firstWhere(
    (T v) => v.name == name,
    orElse: () => throw FormatException('Feld "$key": unbekannter Wert'),
  );
}

List<String> readIdList(Map<String, Object?> json, String key) =>
    readField<List<Object?>>(json, key)
        .map(
          (Object? e) =>
              e is String ? checkId(e, key) : throw FormatException('Feld "$key": kein Text'),
        )
        .toList();
