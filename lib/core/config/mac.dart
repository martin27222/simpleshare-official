// WHAT: Einstellungen nur für macOS (PLAN D15, D28): Tastenkürzel.
// WHY: Plattform-Werte getrennt, damit die anderen Themen frei davon bleiben.

// --- macOS (D15, D28) ---
/// Tastenkürzel „Zwischenablage senden": ⌃⌥⌘V.
/// WHY drei Zusatztasten: kollidiert mit keinem üblichen Kürzel anderer Programme.
const MacHotkey macClipboardHotkey = MacHotkey(
  keyCode: 9, // Taste „V" (Tastennummer von macOS, unabhängig von der Belegung).
  command: true,
  option: true,
  control: true,
  shift: false,
);

/// Ein systemweites Tastenkürzel auf macOS: Tastennummer + Zusatztasten.
class MacHotkey {
  const MacHotkey({
    required this.keyCode,
    required this.command,
    required this.option,
    required this.control,
    required this.shift,
  });

  final int keyCode;
  final bool command;
  final bool option;
  final bool control;
  final bool shift;
}
