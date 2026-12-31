// WHAT: Debug-Log als Datei auf dem Gerät: der Nutzer schaltet es ein, nach 24 h ist es aus und gelöscht, höchstens 2 MB (UX E4).
// WHY: Fehlersuche im Release-Bau ohne eigenen Debug-Bau; die Grenzen verhindern ein vergessenes, endlos wachsendes Log.
// Gleiche Filter wie das Fehlerprotokoll ([redact]); nur als Datei, nie synchronisiert, nie ins System-Log.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/log.dart';

/// WHY statisch wie [ErrorLog]: jede Schicht schreibt über `Log.d`, ohne dass das Log durch alle
/// Konstruktoren gereicht wird; je Prozess gibt es genau ein Gerät.
/// Jeder Dateizugriff läuft über [_run], also nie zwei zugleich und in Aufrufreihenfolge.
abstract final class DebugLog {
  static DateTime Function() _now = DateTime.now;
  static Directory? _dir;
  static DateTime? _until;
  static Timer? _expiry;
  static int _bytes = 0;
  static bool _dropped = false;
  static Future<void> _chain = Future<void>.value();
  static final StringBuffer _pending = StringBuffer();

  /// Ende der Laufzeit, oder `null` = aus.
  static DateTime? get until {
    final DateTime? end = _until;
    return end != null && _now().isBefore(end) ? end : null;
  }

  /// Ab jetzt in [dir] führen.  Gelöscht wird jedes Log ohne gültiges Ende: abgelaufen, Ende
  /// unlesbar oder fehlend, Ende weiter als [config.debugLogDuration] voraus (Uhr verstellt).
  /// WHY im Zweifel löschen: ein Log, dessen Ende unbekannt ist, läge sonst ohne Grenze herum.
  static Future<void> attach(Directory dir) => _run(() async {
    _dir = dir;
    final DateTime? end = await _readUntil(dir);
    final DateTime now = _now();
    final bool valid =
        end != null && now.isBefore(end) && !end.isAfter(now.add(config.debugLogDuration));
    if (!valid) {
      await _off(dir);
      return;
    }
    final File log = _logFile(dir);
    _bytes = await log.exists() ? await log.length() : 0;
    _on(end);
  });

  /// Einschalten für [config.debugLogDuration] ab jetzt; war es aus, beginnt das Log leer.
  static Future<void> start() => _run(() async {
    final Directory dir = _requireDir();
    if (until == null) {
      await _off(dir); // WHY: Zeilen eines abgelaufenen Laufs gehören nicht in den neuen.
    }
    final DateTime end = _now().add(config.debugLogDuration);
    await _stateFile(dir).writeAsString(end.toUtc().toIso8601String(), flush: true);
    _on(end);
  });

  /// Ausschalten, beide Dateien löschen.
  static Future<void> stop() => _run(() async {
    final Directory? dir = _dir;
    dir == null ? _forget() : await _off(dir);
  });

  /// Inhalt leeren; ein- oder ausgeschaltet bleibt, wie es ist.
  static Future<void> clear() => _run(() async {
    final File log = _logFile(_requireDir());
    _pending.clear();
    if (await log.exists()) {
      await log.writeAsString('', flush: true);
    }
    _bytes = 0;
  });

  /// Inhalt zum Kopieren (älteste Zeile zuerst); leer, wenn aus oder nichts geschrieben.
  static Future<String> export() async {
    String text = '';
    await _run(() async {
      final Directory? dir = _dir;
      if (dir != null && until != null && await _logFile(dir).exists()) {
        text = await _logFile(dir).readAsString();
      }
    });
    return text;
  }

  /// Wartet, bis alles geschrieben ist (Tests).
  static Future<void> flush() => _run(() async {});

  /// Nur für Tests: aus, ohne Ordner, mit eigener Uhr.
  static void resetForTest({DateTime Function()? clock}) {
    _now = clock ?? DateTime.now;
    _dir = null;
    _forget();
    _chain = Future<void>.value();
  }

  /// Hängt [op] an die Kette; ein Fehler darin erreicht nur den Aufrufer, nie die nächsten.
  static Future<void> _run(Future<void> Function() op) {
    final Future<void> done = _chain.then((_) => op());
    _chain = done.catchError((Object _) {});
    return done;
  }

  static void _on(DateTime end) {
    _until = end;
    _expiry?.cancel();
    // WHY Zeitgeber: ohne ihn bliebe ein abgelaufenes Log liegen, bis wieder jemand schreibt.
    _expiry = Timer(end.difference(_now()), () => unawaited(stop().catchError((Object _) {})));
    Log.toFile(_write);
  }

  /// Zustand im Speicher auf „aus“ (ohne Dateien).
  static void _forget() {
    Log.toFile(null);
    _expiry?.cancel();
    _expiry = null;
    _until = null;
    _bytes = 0;
    _dropped = false;
    _pending.clear();
  }

  /// Aus und beide Dateien gelöscht.  Nur innerhalb von [_run].
  static Future<void> _off(Directory dir) async {
    _forget();
    for (final File f in <File>[_logFile(dir), _stateFile(dir)]) {
      if (await f.exists()) {
        await f.delete();
      }
    }
  }

  static Directory _requireDir() =>
      _dir ?? (throw StateError('Debug-Log ohne Ordner: zuerst attach'));

  static File _logFile(Directory dir) => File(p.join(dir.path, 'debug.log'));

  static File _stateFile(Directory dir) => File(p.join(dir.path, 'debug_until.txt'));

  /// Gespeichertes Ende; fehlt oder ist unlesbar → `null`.
  static Future<DateTime?> _readUntil(Directory dir) async {
    try {
      final File state = _stateFile(dir);
      return await state.exists() ? DateTime.parse((await state.readAsString()).trim()) : null;
    } on Object catch (_) {
      return null;
    }
  }

  /// Nimmt eine Zeile von `Log.d` an.  Wirft nie, wartet nie: Zeilen sammeln sich in [_pending],
  /// ein Schreibvorgang hängt alle gesammelten auf einmal an.
  /// WHY gesammelt: je Zeile Datei öffnen kostete bei 2000 Zeilen über 30 s (gemessen im Test).
  static void _write(String line) {
    final Directory? dir = _dir;
    if (dir == null) {
      return;
    }
    if (until == null) {
      Log.toFile(null); // WHY sofort: sonst reihte jede weitere Zeile ein eigenes `stop` ein.
      unawaited(stop().catchError((Object _) {}));
      return;
    }
    // WHY Puffergrenze: hängt das Schreiben (Datenträger), wüchse der Speicher sonst ohne Ende.
    if (_pending.length > config.debugLogMaxBytes ~/ 4) {
      _dropped = true;
      return;
    }
    final bool idle = _pending.isEmpty;
    _pending.write('${_now().toUtc().toIso8601String()} ${debugLogLine(line)}\n');
    if (idle) {
      unawaited(_run(() => _drain(dir)));
    }
  }

  static Future<void> _drain(Directory dir) async {
    if (_dropped) {
      _pending.write('(Zeilen verworfen: Puffer voll)\n');
      _dropped = false;
    }
    final String text = _pending.toString();
    _pending.clear();
    if (text.isEmpty || until == null) {
      return;
    }
    try {
      final File log = _logFile(dir);
      await log.writeAsString(text, mode: FileMode.append);
      _bytes += utf8.encode(text).length;
      if (_bytes > config.debugLogMaxBytes) {
        _bytes = await _keepNewerHalf(log);
      }
    } on Object catch (_) {
      // WHY schlucken: Protokollieren darf den Ablauf nie abbrechen; ohne Datei fehlen nur Zeilen.
      // Kein Log.d hier: es schriebe wieder hierher.
    }
  }

  /// Kürzt [log] auf die neuere Hälfte der Höchstgröße, ab einem Zeilenanfang; liefert die neue Größe.
  static Future<int> _keepNewerHalf(File log) async {
    final List<int> all = await log.readAsBytes();
    final int from = all.length - config.debugLogMaxBytes ~/ 2;
    if (from <= 0) {
      return all.length;
    }
    final int lineStart = all.indexOf(10, from) + 1; // 10 = '\n'
    final List<int> kept = lineStart <= 0 ? <int>[] : all.sublist(lineStart);
    await log.writeAsBytes(kept, flush: true);
    return kept.length;
  }
}

/// Zeile für die Datei: nur die erste Zeile, geschwärzt, danach höchstens [config.debugLogMaxLine]
/// Zeichen.  WHY erste Zeile: `FormatException` hängt in `toString` den gelesenen Text (Manifest,
/// Datei) in den Folgezeilen an.  WHY erst schwärzen, dann kürzen: ein an der Grenze angeschnittenes
/// Muster (Anführungszeichen, Adresse) bliebe sonst ungeschwärzt; [redact] ist linear.
String debugLogLine(String line) {
  final int newline = line.indexOf('\n');
  final String first = redact(newline < 0 ? line : '${line.substring(0, newline)} …');
  return first.length <= config.debugLogMaxLine
      ? first
      : '${first.substring(0, config.debugLogMaxLine)} …';
}
