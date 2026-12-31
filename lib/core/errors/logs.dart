// WHAT: Gemeinsamer Einstieg für Fehlerprotokoll und Debug-Log: beide im Datenordner anhängen.
// WHY: der Start hängt beide immer zusammen an; so steht der Dateiname des Fehlerprotokolls an einer Stelle.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:simpleshare/core/errors/debug_log.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/protocol/models.dart';

export 'package:simpleshare/core/errors/error_log.dart';

/// Hängt beide Protokolle an [dir] an (Start, „Neu laden").
Future<void> attachLogs(Directory dir) async {
  await ErrorLog.attach(File(p.join(dir.path, 'errors.json')));
  await DebugLog.attach(dir);
}

/// Text zum Kopieren: App-Version und Gerätetyp zuerst (UX E4), dann der Inhalt.
/// WHY zuerst: eine Meldung ohne Version und Gerät lässt sich keinem Stand zuordnen.
String logReport(String body, {required String version, required DevicePlatform device}) =>
    'SimpleShare ${version.isEmpty ? '-' : version} · ${device.name}\n\n$body';
