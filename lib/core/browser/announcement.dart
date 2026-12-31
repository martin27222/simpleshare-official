// WHAT: Was ein Browser hochladen will (Namen, Größen, Text, Absender) – streng geprüft (PLAN D42).
// WHY: rein und streng: die Angaben kommen von einem Fremden; alles danach verlässt sich auf sie.

import 'dart:convert';

import 'package:simpleshare/core/json_read.dart';
import 'package:simpleshare/core/protocol/filename.dart';

class AnnounceLimits {
  const AnnounceLimits({
    required this.maxBytes,
    required this.maxFiles,
    required this.maxTextBytes,
  });

  /// Längster Absendername (Zeichen) nach dem Bereinigen.
  static const int maxSenderChars = 40;

  /// Alle Dateien zusammen.
  final int maxBytes;
  final int maxFiles;

  /// UTF-8-Bytes des Texts.
  final int maxTextBytes;
}

class AnnouncedFile {
  const AnnouncedFile({required this.name, required this.size});

  /// Bereinigt (ohne Pfad, ohne Steuerzeichen).
  final String name;
  final int size;
}

class Announcement {
  const Announcement({required this.sender, required this.files, required this.text});

  /// Selbst eingetragen, unbestätigt (B6).  `null` = nicht angegeben.
  final String? sender;
  final List<AnnouncedFile> files;

  /// `null` = kein Text.
  final String? text;

  int get totalBytes => files.fold(0, (int sum, AnnouncedFile f) => sum + f.size);
}

/// Wirft [FormatException], wenn etwas fehlt, falsch ist oder eine Grenze überschreitet.
Announcement parseAnnouncement(Object? json, AnnounceLimits limits) {
  if (json is! Map<String, Object?>) {
    throw const FormatException('Ankündigung ist kein Objekt');
  }
  final List<Object?> rawFiles = readOptional<List<Object?>>(json, 'files') ?? const <Object?>[];
  if (rawFiles.length > limits.maxFiles) {
    throw const FormatException('Zu viele Dateien');
  }
  final List<AnnouncedFile> files = rawFiles.map(_file).toList();
  // WHY schrittweise mit Abbruch: riesige Einzelgrößen dürfen die Summe nicht überlaufen lassen.
  int total = 0;
  for (final AnnouncedFile f in files) {
    if (f.size > limits.maxBytes - total) {
      throw const FormatException('Zu groß');
    }
    total += f.size;
  }
  final String? text = _nonEmpty(readOptional<String>(json, 'text'));
  if (text != null && utf8.encode(text).length > limits.maxTextBytes) {
    throw const FormatException('Text zu lang');
  }
  if (files.isEmpty && text == null) {
    throw const FormatException('Nichts angekündigt');
  }
  return Announcement(
    sender: _senderName(readOptional<String>(json, 'sender')),
    files: files,
    text: text,
  );
}

AnnouncedFile _file(Object? raw) {
  if (raw is! Map<String, Object?>) {
    throw const FormatException('Datei-Eintrag ist kein Objekt');
  }
  final int size = readField<int>(raw, 'size');
  if (size < 0) {
    throw const FormatException('Negative Größe');
  }
  return AnnouncedFile(name: sanitizeFileName(readField<String>(raw, 'name')), size: size);
}

String? _nonEmpty(String? text) => text == null || text.isEmpty ? null : text;

/// Steuerzeichen → Leerzeichen, Leerraum zusammengefasst, gekürzt.
String? _senderName(String? raw) {
  if (raw == null) {
    return null;
  }
  final String cleaned = raw
      .replaceAll(RegExp('[\x00-\x1f\x7f-\x9f\u200e\u200f\u202a-\u202e\u2066-\u2069]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) {
    return null;
  }
  final List<int> runes = cleaned.runes.toList();
  return runes.length <= AnnounceLimits.maxSenderChars
      ? cleaned
      : String.fromCharCodes(runes.take(AnnounceLimits.maxSenderChars)).trimRight();
}
