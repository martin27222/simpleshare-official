// WHAT: JSON-Dateien atomar schreiben (tmp + rename) und lesen (PROTOCOL §8); unter Windows mit kurzer Wiederholung, solange die Datei gesperrt ist.
// WHY: ein Absturz mitten im Schreiben darf nie eine halbe Zustandsdatei hinterlassen.

import 'dart:convert';
import 'dart:io';

import 'package:simpleshare/core/config.dart' as config;

/// Windows-Fehler „Zugriff verweigert" und „Freigabeverletzung".
const Set<int> _lockedCodes = <int>{5, 32};

/// Führt [op] aus; ist die Datei gesperrt und [enabled], bis zu `config.lockedFileAttempts` Mal.
/// WHY nur Windows: Dart öffnet Dateien dort ohne `FILE_SHARE_DELETE`; liest die Oberfläche eine
/// Zustandsdatei, während der Abgleich sie per Umbenennen ersetzt, scheitert das Umbenennen.
Future<T> retryWhileLocked<T>(Future<T> Function() op, {required bool enabled}) async {
  for (int attempt = 1; ; attempt++) {
    try {
      return await op();
    } on FileSystemException catch (e) {
      final bool locked = _lockedCodes.contains(e.osError?.errorCode);
      if (!enabled || !locked || attempt >= config.lockedFileAttempts) {
        rethrow;
      }
      await Future<void>.delayed(config.lockedFileRetryDelay);
    }
  }
}

Future<T> _guarded<T>(Future<T> Function() op) => retryWhileLocked(op, enabled: Platform.isWindows);

/// Löscht [entity] (Ordner mit Inhalt); unter Windows mit kurzen Wiederholungen, solange ein
/// anderer Zugriff die Datei offen hält.
/// WHY: Dart öffnet unter Windows ohne FILE_SHARE_DELETE; liest der Direkt-Server noch, scheitert
/// das Löschen sonst und das Element bliebe für immer liegen.
Future<void> deleteWhileLocked(FileSystemEntity entity) =>
    _guarded(() => entity.delete(recursive: entity is Directory));

Future<void> writeBytesAtomic(File file, List<int> bytes) async {
  await file.parent.create(recursive: true);
  final File tmp = File('${file.path}.tmp');
  await _guarded(() => tmp.writeAsBytes(bytes, flush: true));
  await _guarded(() => tmp.rename(file.path));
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
    text = await _guarded(file.readAsString);
  } on PathNotFoundException {
    return null;
  }
  final Object? parsed = jsonDecode(text);
  if (parsed is Map<String, Object?>) {
    return parsed;
  }
  throw FormatException('Kein JSON-Objekt: ${file.path}');
}
