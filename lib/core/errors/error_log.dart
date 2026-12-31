// WHAT: Zentrales Fehlerprotokoll (UX E1, E2; Constitution § Fehlerprotokoll): ein Eintrag je Fehler, den der Nutzer sieht oder der unerwartet im Hintergrund auftritt; die Fehlernummer verbindet beides.
// WHY: statisch wie `Log`: jede Schicht (Oberfläche, Knoten, Sync) meldet, ohne dass das Protokoll durch alle Konstruktoren gereicht wird; je Prozess gibt es genau ein Gerät.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/log.dart';

/// Ein Eintrag; Texte sind schon geschwärzt ([redact]).
class ErrorEntry {
  const ErrorEntry({
    required this.code,
    required this.time,
    required this.kind,
    required this.flow,
    required this.message,
    required this.stack,
    required this.version,
  });

  factory ErrorEntry.fromJson(Map<String, Object?> json) => ErrorEntry(
    code: json['code']! as String,
    time: DateTime.parse(json['time']! as String),
    kind: json['kind']! as String,
    flow: json['flow']! as String,
    message: json['message']! as String,
    stack: json['stack']! as String,
    version: json['version']! as String,
  );

  /// Fehlernummer, wie sie die Meldung zeigt (z. B. `K7Q2M9XD`).
  final String code;
  final DateTime time;

  /// Art des Fehlers (Typname).
  final String kind;

  /// Ablauf, in dem er auftrat (z. B. `start`, `sync`, Name des Bildschirms).
  final String flow;
  final String message;
  final String stack;

  /// App-Version; leer = lokaler Bau.
  final String version;

  Map<String, Object?> toJson() => <String, Object?>{
    'code': code,
    'time': time.toUtc().toIso8601String(),
    'kind': kind,
    'flow': flow,
    'message': message,
    'stack': stack,
    'version': version,
  };
}

/// Zeichen der Fehlernummer: Ziffern und Großbuchstaben ohne I, L, O, U.
/// WHY: am Telefon vorgelesen sind 1/I/L und 0/O nicht zu verwechseln.
const String errorCodeAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const int errorCodeLength = 8;

/// Stack-Zeilen je Eintrag.  WHY: die obersten Zeilen zeigen die Stelle; der Rest bläht nur auf.
const int _stackLines = 30;

abstract final class ErrorLog {
  static final Random _random = Random.secure();
  static DateTime Function() _now = DateTime.now;
  static List<ErrorEntry> _entries = <ErrorEntry>[];
  static final List<DateTime> _recent = <DateTime>[];
  static File? _file;
  static Future<void> _writes = Future<void>.value();

  /// Einträge, älteste zuerst.
  static List<ErrorEntry> get entries => List<ErrorEntry>.unmodifiable(_entries);

  /// Ab jetzt in [file] speichern; vorhandene Einträge dort werden übernommen.
  /// WHY nachträglich: der Ordner steht erst nach dem ersten Plattform-Aufruf fest, ein Fehler
  /// davor landet trotzdem im Protokoll (zunächst nur im Speicher).
  static Future<void> attach(File file) async {
    // WHY: „Neu laden" nach gescheitertem Start ruft erneut; sonst stünde jeder Eintrag doppelt.
    if (_file?.path == file.path) {
      return;
    }
    // WHY nicht auf frühere Schreibvorgänge warten: sie betreffen die alte Datei, und ein halb
    // geschriebener Stand ist dank Zwischendatei nie zu lesen.
    final List<ErrorEntry> stored = await _read(file);
    _file = file;
    _writes = Future<void>.value();
    _entries = _pruned(<ErrorEntry>[...stored, ..._entries]);
    _persist();
  }

  /// Schreibt einen Eintrag und liefert die Fehlernummer für die Meldung.  Wirft nie.
  static String record(Object error, StackTrace? stack, {required String flow}) {
    try {
      final DateTime now = _now();
      final String kind = error.runtimeType.toString();
      final String message = redact(_describe(error));
      // WHY: ein Fehler, der sich bei jedem Abruf wiederholt, belegt nur einen Eintrag; die
      // Meldung nennt dann dessen Nummer.
      for (final ErrorEntry e in _entries.reversed) {
        if (now.difference(e.time) >= config.errorLogRepeatWindow) {
          break;
        }
        if (e.kind == kind && e.flow == flow && e.message == message) {
          return e.code;
        }
      }
      _recent.removeWhere((DateTime t) => now.difference(t) >= const Duration(minutes: 1));
      if (_recent.length >= config.errorLogPerMinute && _entries.isNotEmpty) {
        // WHY Nummer des neuesten Eintrags: jede gezeigte Nummer steht im Protokoll; bei einer
        // Flut ist der Eintrag davor der aufschlussreiche.
        Log.d('fehler', 'gedrosselt: $kind in $flow');
        return _entries.last.code;
      }
      _recent.add(now);
      final ErrorEntry entry = ErrorEntry(
        code: _newCode(),
        time: now,
        kind: kind,
        flow: flow,
        message: message,
        stack: redact((stack?.toString() ?? '').split('\n').take(_stackLines).join('\n')),
        version: config.appVersion,
      );
      _entries = _pruned(<ErrorEntry>[..._entries, entry]);
      Log.d('fehler', '${entry.code} $kind in $flow: $message');
      _persist();
      return entry.code;
    } on Object catch (e) {
      // WHY schlucken: das Protokoll darf den Ablauf, der gerade scheitert, nie selbst abbrechen.
      Log.d('fehler', 'Protokoll gescheitert: $e');
      return _fallbackCode();
    }
  }

  /// Text des Fehlers.  WHY ohne `source`: `FormatException` zeigt sonst einen Ausschnitt der
  /// gelesenen Daten (Einstellungen, Manifest mit Datei- und Gerätenamen).
  static String _describe(Object error) => switch (error) {
    FormatException(:final String message) => 'FormatException: $message',
    _ => '$error',
  };

  /// Alle Einträge als Text zum Kopieren (neueste zuerst).
  static String export() => <String>[
    for (final ErrorEntry e in _entries.reversed)
      '${e.code}  ${e.time.toUtc().toIso8601String()}  ${e.version.isEmpty ? '-' : e.version}  '
          '${e.flow}  ${e.kind}\n${e.message}\n${e.stack}',
  ].join('\n\n');

  /// Alle Einträge löschen (Einstellungen › Fehler › Leeren); die Datei bleibt, leer.
  static Future<void> clear() {
    _entries = <ErrorEntry>[];
    _recent.clear();
    _persist();
    return _writes;
  }

  /// Wartet, bis alles geschrieben ist (Tests, Beenden).
  static Future<void> flush() => _writes;

  /// Nur für Tests: leerer Zustand, ohne Datei, mit eigener Uhr.
  static void resetForTest({DateTime Function()? clock}) {
    _now = clock ?? DateTime.now;
    _entries = <ErrorEntry>[];
    _recent.clear();
    _file = null;
    _writes = Future<void>.value();
  }

  /// Nummer ohne Zufallsquelle (aus der Uhr), falls selbst das Protokoll scheitert.
  static String _fallbackCode() {
    int n = DateTime.now().microsecondsSinceEpoch;
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < errorCodeLength; i++) {
      out.write(errorCodeAlphabet[n % errorCodeAlphabet.length]);
      n ~/= errorCodeAlphabet.length;
    }
    return out.toString();
  }

  static String _newCode() => String.fromCharCodes(
    List<int>.generate(
      errorCodeLength,
      (_) => errorCodeAlphabet.codeUnitAt(_random.nextInt(errorCodeAlphabet.length)),
    ),
  );

  static List<ErrorEntry> _pruned(List<ErrorEntry> all) {
    final DateTime now = _now();
    final List<ErrorEntry> fresh = all
        .where((ErrorEntry e) => now.difference(e.time) < config.errorLogMaxAge)
        .toList();
    return fresh.length <= config.errorLogMaxEntries
        ? fresh
        : fresh.sublist(fresh.length - config.errorLogMaxEntries);
  }

  static Future<List<ErrorEntry>> _read(File file) async {
    try {
      if (!await file.exists()) {
        return <ErrorEntry>[];
      }
      final Object? json = jsonDecode(await file.readAsString());
      return <ErrorEntry>[
        for (final Object? e in json! as List<Object?>)
          ErrorEntry.fromJson((e! as Map<Object?, Object?>).cast<String, Object?>()),
      ];
    } on Object catch (e) {
      // WHY neu beginnen: ein beschädigtes Protokoll darf den Start nicht verhindern.
      Log.d('fehler', 'Protokoll unlesbar, beginne neu: $e');
      return <ErrorEntry>[];
    }
  }

  /// Schreibt nacheinander (nie zwei Schreibvorgänge zugleich), ohne den Aufrufer warten zu lassen.
  static void _persist() {
    final File? file = _file;
    if (file == null) {
      return;
    }
    final String text = jsonEncode(<Object?>[for (final ErrorEntry e in _entries) e.toJson()]);
    _writes = _writes.then((_) async {
      try {
        // WHY über eine Zwischendatei: ein Absturz beim Schreiben ließe sonst eine halbe Datei
        // zurück, und das Protokoll des Absturzes ginge beim nächsten Start verloren.
        final File temp = File('${file.path}.tmp');
        await temp.writeAsString(text, flush: true);
        await temp.rename(file.path);
      } on Object catch (e) {
        // WHY schlucken: ohne Datei bleibt der Eintrag im Speicher; Protokollieren wirft nie.
        Log.d('fehler', 'Protokoll nicht zu speichern: $e');
      }
    });
  }
}

/// Entfernt, was Personen, Inhalte oder Geheimnisse verraten kann (Constitution § Privacy).
/// WHY zusätzlich zu „Texte nie aus Inhalten bauen": Fehler von System und Bibliotheken (Datei,
/// Netz, WebDAV) tragen Pfade, Adressen und Kontonamen in ihrem Text.
String redact(String text) {
  String out = text.split('\n').map(_redactFilePaths).join('\n');
  for (final (RegExp pattern, String Function(Match) replace) in _rules) {
    out = out.replaceAllMapped(pattern, replace);
  }
  return out;
}

/// Pfad in Datei-Fehlern einer Zeile: `path = '…'` bis „' (OS Error“ bzw. zum letzten `'`, und
/// Swift `NSFilePath=…` bis „, NS“, `}` bzw. Zeilenende – auch mit Apostroph, Komma oder
/// Leerzeichen im Namen.  WHY ohne RegExp: das Ende steht hinter beliebig vielen Zeichen; eine
/// RegExp probierte es von jedem Anfang neu (quadratisch), `indexOf` sucht je Zeile einmal.
String _redactFilePaths(String line) {
  String out = line;
  final int path = out.indexOf("path = '");
  if (path >= 0) {
    final int from = path + "path = '".length;
    int end = out.indexOf("' (OS Error", from);
    if (end < 0) {
      end = out.lastIndexOf("'");
    }
    if (end >= from) {
      out = '${out.substring(0, path)}path = <pfad>${out.substring(end + 1)}';
    }
  }
  final int ns = out.indexOf('NSFilePath=');
  if (ns >= 0) {
    final int from = ns + 'NSFilePath='.length;
    final List<int> ends = <int>[
      out.indexOf(', NS', from),
      out.indexOf('}', from),
    ].where((int i) => i >= 0).toList();
    final int end = ends.isEmpty ? out.length : ends.reduce((int a, int b) => a < b ? a : b);
    out = '${out.substring(0, ns)}NSFilePath=<pfad>${out.substring(end)}';
  }
  return out;
}

String Function(Match) _always(String placeholder) =>
    (_) => placeholder;

final List<(RegExp, String Function(Match))> _rules = <(RegExp, String Function(Match))>[
  // Quelltext im Stack (Debug-Bau): nur der Dateiname.  WHY: der Pfad nennt den Nutzerordner.
  // WHY Teile ohne `/`: `\S*` vor dem letzten `/` probierte jede Teilung neu (quadratisch, 40 KB = 4,5 s).
  (RegExp(r'file:///(?:[^\s/)]+/)*([^/\s)]+\.dart)'), (Match m) => m[1]!),
  // Text in Anführungszeichen: System und Bibliotheken setzen dort Pfade und Namen ein (auch mit
  // Leerzeichen, die die Pfad-Regel nicht übergreift).
  (RegExp(r"'[^'\n]*'"), _always("'<text>'")),
  (RegExp(r'"[^"\n]*"'), _always('"<text>"')),
  // URL mit Schema (WebDAV-Adresse, Link mit Schlüssel im #-Teil).
  // WHY Rückblick `(?<!…)` vor URL und E-Mail: nur am Anfang eines Worts beginnen; sonst probiert
  // die Suche jede Stelle eines langen Worts neu (quadratisch: 1 KB Text brauchte 20 ms).
  (RegExp(r'(?<![A-Za-z0-9+.\-])[A-Za-z0-9+.\-]+://\S+'), _always('<url>')),
  (RegExp(r'(?<![\w.+\-])[\w.+\-]+@[\w\-]+(?:\.[\w\-]+)+'), _always('<email>')),
  // Pfad: beginnt am Wortanfang mit / oder Laufwerk; mindestens zwei Teile.
  // WHY Wortanfang: `package:simpleshare/…` in Stack-Zeilen bleibt lesbar.
  (
    RegExp(r'''(?<=^|[\s'"(=,\[])(?:[A-Za-z]:)?(?:[\\/][^\s\\/'"),\]]+){2,}[\\/]?'''),
    _always('<pfad>'),
  ),
  (RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b'), _always('<ip>')),
  // Rechnername ohne Schema: so nennen `SocketException` und TLS-Fehler den Server.
  (RegExp(r'\b(address|host)( = |: )[^\s,)]+'), (Match m) => '${m[1]}${m[2]}<host>'),
  (RegExp(r'\b(CN|O|OU)=[^,/\n]+'), (Match m) => '${m[1]}=<name>'),
  // IPv6: nur mit „::" oder mindestens fünf Doppelpunkten (sonst wären Uhrzeiten betroffen).
  (
    RegExp(r'(?<![\w:])[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?![\w:])'),
    (Match m) {
      final String s = m[0]!;
      return s.contains('::') || ':'.allMatches(s).length >= 5 ? '<ip>' : s;
    },
  ),
  // Lange Kennungen und Schlüssel (Geräte-, Element-Ids, Hex, Base64): mit Ziffer, ab 20 Zeichen.
  // WHY mit Ziffer: lange Typnamen in Stack-Zeilen bleiben lesbar.
  (RegExp(r'[A-Za-z0-9+=_\-]{20,}'), (Match m) => m[0]!.contains(RegExp(r'\d')) ? '<id>' : m[0]!),
];
