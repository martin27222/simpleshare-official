// WHAT: Dateinamen aus fremden Manifesten bereinigen (PLAN D26, PROTOCOL §4 „name").
// WHY: ein Dateiname darf nie den Speicherort bestimmen (Lehre aus LocalSend CVE-2025-27142).

import 'dart:convert';

import 'package:path/path.dart' as p;

const String fallbackFileName = 'datei';
const int _maxNameBytes = 200;
const int _maxExtensionLength = 16;

/// Steuerzeichen, Trenner und Zeichen, die Dateisysteme nicht erlauben.
final RegExp _forbidden = RegExp(r'[\x00-\x1f\x7f<>:"|?*]');

/// Unsichtbare Richtungszeichen.  WHY: „foto\u202egpj.exe" sähe wie „fotoexe.jpg" aus.
final RegExp _bidiControls = RegExp('[\u200e\u200f\u202a-\u202e\u2066-\u2069]');

/// Gerätenamen von Windows („CON", „nul.txt", „COM1 .log" …).  WHY: Schreiben auf einen solchen
/// Namen trifft dort ein Gerät statt einer Datei.
final RegExp _windowsDevice = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³]|conin\$|conout\$) *(\.|$)',
  caseSensitive: false,
);

/// Liefert einen Namen ohne Pfadanteil, der sich gefahrlos in einem Zielordner anlegen lässt.
String sanitizeFileName(String name) {
  final String lastSegment = name.split(RegExp(r'[/\\]')).last;
  String cleaned = lastSegment
      .replaceAll(_bidiControls, '')
      .replaceAll(_forbidden, '_')
      .trim()
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (cleaned.startsWith('.')) {
    // WHY: keine versteckten Dateien und kein „.." als Name.
    cleaned = cleaned.replaceFirst(RegExp(r'^\.+'), '_');
  }
  if (cleaned.isEmpty) {
    return fallbackFileName;
  }
  if (_windowsDevice.hasMatch(cleaned)) {
    cleaned = '_$cleaned';
  }
  return _truncate(cleaned);
}

/// [name] oder, falls schon in [taken], „name (2).ext“, „name (3).ext“ …; trägt das Ergebnis in
/// [taken] ein.  WHY: Empfänger bekommt nie zwei gleich benannte Einträge (ZIP, Link).
String uniqueFileName(String name, Set<String> taken) {
  String candidate = name;
  for (int n = 2; !taken.add(candidate); n++) {
    candidate = '${p.withoutExtension(name)} ($n)${p.extension(name)}';
  }
  return candidate;
}

/// Kürzt auf [_maxNameBytes] UTF-8-Bytes und behält die Endung.
String _truncate(String name) {
  if (utf8.encode(name).length <= _maxNameBytes) {
    return name;
  }
  final int dot = name.lastIndexOf('.');
  final bool hasExtension = dot > 0 && name.length - dot - 1 <= _maxExtensionLength;
  final String extension = hasExtension ? name.substring(dot) : '';
  final List<int> stemRunes = (hasExtension ? name.substring(0, dot) : name).runes.toList();
  final int budget = _maxNameBytes - utf8.encode(extension).length;
  while (utf8.encode(String.fromCharCodes(stemRunes)).length > budget) {
    stemRunes.removeLast();
  }
  return '${String.fromCharCodes(stemRunes)}$extension';
}
