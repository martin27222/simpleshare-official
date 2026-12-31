// WHAT: JSON-Dateien atomar schreiben (tmp + rename) und lesen (PROTOCOL §8).
// WHY: ein Absturz mitten im Schreiben darf nie eine halbe Zustandsdatei hinterlassen.

import 'dart:convert';
import 'dart:io';

Future<void> writeBytesAtomic(File file, List<int> bytes) async {
  await file.parent.create(recursive: true);
  final File tmp = File('${file.path}.tmp');
  await tmp.writeAsBytes(bytes, flush: true);
  await tmp.rename(file.path);
}

Future<void> writeJsonAtomic(File file, Map<String, Object?> json) =>
    writeBytesAtomic(file, utf8.encode(jsonEncode(json)));

/// `null`, wenn die Datei fehlt.  Wirft [FormatException], wenn sie kein JSON-Objekt enthält.
/// WHY kein stilles Zurücksetzen: eine kaputte Zustandsdatei soll auffallen, nicht Daten verlieren.
Future<Map<String, Object?>?> readJsonFile(File file) async {
  // WHY lesen und Fehlen abfangen statt vorher `exists()`: zwischen Prüfung und Lesen kann ein
  // anderer Ablauf die Datei löschen (z. B. Zustellen entfernt ein Inbox-Element, während der
  // Sync-Lauf die Inbox liest) – dann gilt ebenfalls „fehlt".
  final String text;
  try {
    text = await file.readAsString();
  } on PathNotFoundException {
    return null;
  }
  final Object? parsed = jsonDecode(text);
  if (parsed is Map<String, Object?>) {
    return parsed;
  }
  throw FormatException('Kein JSON-Objekt: ${file.path}');
}
