// WHAT: Einzige Quelle für Farben und Abstände der Oberfläche (README.md § Rules).
// WHY: ein Wert an einer Stelle → Aussehen bleibt einheitlich und lässt sich an einem Ort ändern.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/settings.dart';

abstract final class Gap {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 16;
  static const double l = 24;
}

abstract final class AppColors {
  /// Grundton für das neutrale Farbschema.
  /// WHY grau statt Akzent: eine Farbe ohne Bedeutung wird als Bedeutung gelesen (UX C1).
  static const Color seed = Color(0xFF808080);
  static const Color ok = Color(0xFF2E7D32);
  static const Color bad = Color(0xFFC62828);

  /// QR-Codes: immer schwarz auf weiß (Kontrast für Kameras), unabhängig vom Design.
  static const Color qrDark = Color(0xFF000000);
  static const Color qrLight = Color(0xFFFFFFFF);
}

/// Höhe der großen Senden-Knöpfe auf dem Startbildschirm.
/// WHY 60: Material-Standard 40 + 50 %; am Handy seltener daneben getippt.
const double sendButtonHeight = 60;

/// Knöpfe über die volle Breite?  Am Handy ja, am Desktop so schmal wie der Inhalt (UX M1).
/// WHY Ausnahme Handy: mit dem Daumen seltener daneben getippt; mit der Maus wirkt ein Knopf über
/// die ganze Zeile wie eine Fläche, nicht wie ein Knopf.
bool fullWidthButtons(TargetPlatform platform) => switch (platform) {
  TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia => true,
  TargetPlatform.macOS || TargetPlatform.linux || TargetPlatform.windows => false,
};

/// Eine Umdrehung eines Symbols, solange ein Auftrag läuft.
const Duration spinPeriod = Duration(seconds: 1);

/// Ab dieser Zeilenbreite steht eine Auswahl rechts neben ihrem Titel, darunter unter ihm (UX R1).
const double choiceTileMinWidth = 480;

/// Breite, ab der Inhalte nicht weiter wachsen (Tablet, später Desktop).
const double contentMaxWidth = 640;

/// Wahl aus den Einstellungen → Flutter (UX S3).
ThemeMode themeModeOf(ThemeChoice choice) => switch (choice) {
  ThemeChoice.system => ThemeMode.system,
  ThemeChoice.light => ThemeMode.light,
  ThemeChoice.dark => ThemeMode.dark,
};

// ux-regel: C1
ThemeData appTheme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: AppColors.seed,
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
  ),
  useMaterial3: true,
);

/// Wörter-Codes (Gruppen-Code, Prüfcode): gut lesbar, gleich breite Zeichen.
TextStyle codeStyle(BuildContext context) =>
    Theme.of(context).textTheme.titleMedium!
        .copyWith(fontFamily: 'monospace', fontWeight: FontWeight.w600);
