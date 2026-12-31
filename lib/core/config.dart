// WHAT: Einstieg zu allen Intervallen, Grenzen und Fristen (PLAN D8–D10, D18, D29); je Thema eine Datei in `config/`.
// WHY: eine Fundstelle für Schwellen (cc Dart-Zusatz „Konfiguration“), Dateigrenze 400 bleibt.
// USAGE: immer `import 'package:simpleshare/core/config.dart' as config;` → `config.chunkBytes`.
// WHY Präfix statt Klasse je Thema: Zugriff bleibt `config.x` wie früher `Config.x`, ohne Thema im Namen.

export 'package:simpleshare/core/config/direct.dart';
export 'package:simpleshare/core/config/link.dart';
export 'package:simpleshare/core/config/log.dart';
export 'package:simpleshare/core/config/mac.dart';
export 'package:simpleshare/core/config/nearby.dart';
export 'package:simpleshare/core/config/protocol.dart';
export 'package:simpleshare/core/config/sync.dart';
export 'package:simpleshare/core/config/transfer.dart';
