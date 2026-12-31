// WHAT: Gemeinsame Test-Helfer: Speicher im Arbeitsspeicher, Temp-Ordner, schnelle KDF-Parameter.
// WHY: jede Testdatei baut Geräte gleich auf; Abweichungen wären versteckte Fehlerquellen.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/kdf.dart';
import 'package:simpleshare/core/errors/debug_log.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/secret_store.dart';

/// Wie der echte Speicher: lehnt Namen ab, die Android nicht annimmt (`secretNamePattern`).
class MemorySecretStore implements SecretStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[_checked(key)];

  @override
  Future<void> write(String key, String value) async => values[_checked(key)] = value;

  @override
  Future<void> delete(String key) async => values.remove(_checked(key));

  static String _checked(String key) => secretNamePattern.hasMatch(key)
      ? key
      : throw ArgumentError.value(key, 'key', 'Ungültiger Name');
}

/// Kleinste erlaubte Argon2id-Parameter.  WHY: Tests sollen Sekunden dauern, nicht Minuten;
/// die echten Parameter prüft der Testvektor in `crypto_test.dart`.
KdfParams fastKdf() => KdfParams(
  memoryKiB: config.argon2MinMemoryKiB,
  iterations: config.argon2MinIterations,
  parallelism: 1,
  salt: randomBytes(config.kdfSaltBytes),
);

/// Temp-Ordner, der nach dem Test gelöscht wird.
Future<Directory> tempDir() async {
  final Directory dir = await Directory.systemTemp.createTemp('simpleshare_test_');
  addTearDown(() async {
    // WHY: Fehlerprotokoll und Debug-Log sind statisch und schreiben sonst weiter in die Datei eines schon
    // gelöschten Ordners (der Controller hängt `errors.json` im Temp-Ordner an); dann scheiterte
    // das Löschen zufällig mit „Directory not empty“.  Kein `flush`: in Widget-Tests (Test-Uhr)
    // endet ein dort begonnener Dateizugriff nie.
    ErrorLog.resetForTest();
    DebugLog.resetForTest();
    _deleteRetrying(dir);
  });
  return dir;
}

/// Löscht [dir]; ein noch laufender Schreibzugriff eines beendeten Knotens kann zwischen Auflisten und
/// Löschen eine Datei anlegen („Directory not empty“) → bis zu 3 Versuche, danach der Fehler.
/// WHY synchron: in Widget-Tests (Test-Uhr) endet weder `Future.delayed` noch ein dort begonnener Zugriff.
void _deleteRetrying(Directory dir) {
  for (int attempt = 1; ; attempt++) {
    try {
      dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 3) {
        rethrow;
      }
    }
  }
}

Future<LocalStore> tempStore() async => LocalStore(await tempDir());
