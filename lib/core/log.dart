// WHAT: Zentrales Debug-Logging: Konsole nur im Debug-Build, Datei nur bei vom Nutzer eingeschaltetem Debug-Log.
// WHY: Produktiv-Logs könnten Namen, Adressen oder IDs preisgeben.  Regel: nie Schlüssel, Codes, Passwörter oder Inhalte loggen.

typedef LogSink = void Function(String line);

abstract final class Log {
  /// Wie Flutters `kDebugMode`, aber ohne Flutter-Abhängigkeit (Kern = reines Dart).
  static const bool enabled =
      !bool.fromEnvironment('dart.vm.product') && !bool.fromEnvironment('dart.vm.profile');

  static LogSink _sink = _printSink;

  /// Debug-Log als Datei (`DebugLog`), nur solange der Nutzer es eingeschaltet hat.
  /// WHY als Rückruf: `Log` bleibt ohne Abhängigkeit; `DebugLog` filtert und begrenzt selbst.
  static LogSink? _fileSink;

  static void toFile(LogSink? sink) => _fileSink = sink;

  /// Nur für Tests: Ausgabe umleiten.
  static void redirect(LogSink sink) => _sink = sink;

  static void resetSink() => _sink = _printSink;

  static void d(String tag, String message) {
    final LogSink? file = _fileSink;
    if (!enabled && file == null) {
      return;
    }
    final String line = '[$tag] $message';
    if (enabled) {
      _sink(line);
    }
    file?.call(line);
  }

  static void _printSink(String line) {
    // ignore: avoid_print
    print(line);
  }
}
