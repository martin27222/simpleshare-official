// WHAT: Zustandsdateien: Wiederholung bei gesperrter Datei (Windows), sonst sofortiger Fehler.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/store/json_file.dart';

FileSystemException _locked() =>
    const FileSystemException('gesperrt', 'state.json', OSError('Freigabeverletzung', 32));

void main() {
  test('Gesperrt: wiederholt, bis es klappt', () async {
    int calls = 0;
    final int result = await retryWhileLocked(() async {
      calls++;
      if (calls < 3) {
        throw _locked();
      }
      return 7;
    }, enabled: true);
    expect(result, 7);
    expect(calls, 3);
  });

  test('Gesperrt bleibt gesperrt: nach der Grenze kommt der Fehler', () async {
    int calls = 0;
    await expectLater(
      retryWhileLocked<int>(() async {
        calls++;
        throw _locked();
      }, enabled: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(calls, config.lockedFileAttempts);
  });

  test('Anderer Fehler oder nicht Windows: sofort', () async {
    int calls = 0;
    Future<int> other() async {
      calls++;
      throw const FileSystemException('fehlt', 'x', OSError('nicht gefunden', 2));
    }

    await expectLater(retryWhileLocked(other, enabled: true), throwsA(isA<FileSystemException>()));
    await expectLater(
      retryWhileLocked<int>(() async {
        calls++;
        throw _locked();
      }, enabled: false),
      throwsA(isA<FileSystemException>()),
    );
    expect(calls, 2);
  });
}
