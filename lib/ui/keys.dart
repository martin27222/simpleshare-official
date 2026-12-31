// WHAT: Tastenkürzel der App an einer Stelle: Taste, Beschriftung im Tooltip, Bindung (UX K1–K3, K8).
// WHY: ein Modul: Taste und Beschriftung bleiben gleich, und Cmd und Ctrl werden immer beide gebunden.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/ui/undo.dart';

/// Alle Tasten der App; Tasten aus der Standard-Tabelle (UX_HARD K3).
enum AppKey {
  /// Einstellungen öffnen: Cmd/Ctrl+,
  settings(LogicalKeyboardKey.comma, withModifier: true, symbol: ','),

  /// Innerste Ebene verlassen: Esc
  leave(LogicalKeyboardKey.escape, withModifier: false, symbol: 'Esc'),

  /// Angezeigte Rückgängig-Meldung zurücknehmen: Cmd/Ctrl+Z (UX D1)
  undo(LogicalKeyboardKey.keyZ, withModifier: true, symbol: 'Z'),

  /// Hauptknopf eines kleinen Formulars: Enter (UX K4)
  confirm(LogicalKeyboardKey.enter, withModifier: false, symbol: '↵', word: 'Enter'),

  /// Hauptknopf eines größeren Formulars, Speichern: Cmd/Ctrl+Enter (UX K4)
  save(LogicalKeyboardKey.enter, withModifier: true, symbol: '↵', word: 'Enter');

  const AppKey(this.key, {required this.withModifier, required this.symbol, String? word})
    : word = word ?? symbol;

  final LogicalKeyboardKey key;

  /// Mit Cmd (Mac) bzw. Ctrl (sonst).
  final bool withModifier;

  /// Taste ohne Modifier, so wie sie im Tooltip steht: Mac-Symbol bzw. Wort (UX K2).
  final String symbol;
  final String word;

  /// WHY beide Modifier auf jeder Plattform: Mac-Nutzer mit externer Tastatur drücken oft Ctrl (K2).
  /// WHY ohne Wiederholung: eine gehaltene Enter-Taste liefe sonst durch mehrere Schritte (z. B.
  /// Code prüfen → Beitritt bestätigen, ohne die Geräteliste gesehen zu haben).
  List<SingleActivator> get activators => withModifier
      ? <SingleActivator>[
          SingleActivator(key, meta: true, includeRepeats: false),
          SingleActivator(key, control: true, includeRepeats: false),
        ]
      : <SingleActivator>[SingleActivator(key, includeRepeats: false)];
}

/// Mac und iPad: Symbole (⌘); sonst Wörter (Ctrl+).
bool _macSymbols(TargetPlatform platform) =>
    platform == TargetPlatform.macOS || platform == TargetPlatform.iOS;

/// Tasten im Tooltip nur, wo es meist eine Tastatur gibt.
/// WHY nicht am Handy: dort steht sonst bei fast jedem Tippen auf einen Knopf ein „(Ctrl+,)" ohne Nutzen.
bool _showsKeys(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS || TargetPlatform.linux || TargetPlatform.windows => true,
  TargetPlatform.android || TargetPlatform.iOS || TargetPlatform.fuchsia => false,
};

/// Beschriftung der Taste: „⌘," auf dem Mac, „Ctrl+," sonst, „Esc" überall.
String keyLabel(AppKey key, TargetPlatform platform) =>
    switch ((key.withModifier, _macSymbols(platform))) {
      (false, true) => key.symbol,
      (false, false) => key.word,
      (true, true) => '⌘${key.symbol}',
      (true, false) => 'Ctrl+${key.word}',
    };

/// Tooltip mit Taste, z. B. „Einstellungen (⌘,)" (K1).
String withKey(String label, AppKey key, TargetPlatform platform) =>
    _showsKeys(platform) ? '$label (${keyLabel(key, platform)})' : label;

/// Was eine Taste tut.  [enabled] `false` = die Taste geht weiter an das, was darüber liegt
/// (z. B. Cmd/Ctrl+Z an das Textfeld, UX K3).
class KeyAction {
  const KeyAction(this.run, {this.enabled = _always});

  final VoidCallback run;
  final bool Function() enabled;

  static bool _always() => true;
}

class _KeyIntent extends Intent {
  const _KeyIntent(this.key);

  final AppKey key;
}

class _KeyActions extends Action<_KeyIntent> {
  _KeyActions(this.keys);

  final Map<AppKey, KeyAction> keys;

  @override
  bool isEnabled(_KeyIntent intent) => keys[intent.key]!.enabled();

  @override
  Object? invoke(_KeyIntent intent) {
    keys[intent.key]!.run();
    return null;
  }
}

/// [child] mit Tooltip „Beschriftung (Taste)" (K1); wo keine Tasten gezeigt werden, ohne.
Widget keyTooltip(BuildContext context, String label, AppKey key, Widget child) {
  final TargetPlatform platform = Theme.of(context).platform;
  return _showsKeys(platform)
      ? Tooltip(message: withKey(label, key, platform), child: child)
      : child;
}

/// Bindet [keys] an einen Fokus-Bereich um die ganze Seite.
/// WHY FocusScope statt Focus: ein Feld, das den Fokus verliert, gibt ihn an den nächsten Bereich
/// ab; so wirken die Tasten auch nach einem Klick neben ein Feld (K8).
/// WHY Shortcuts + Actions statt CallbackShortcuts: eine gesperrte Aktion lässt die Taste durch.
class KeyScope extends StatelessWidget {
  const KeyScope({required this.keys, required this.child, super.key});

  final Map<AppKey, KeyAction> keys;
  final Widget child;

  @override
  Widget build(BuildContext context) => Shortcuts(
    shortcuts: <ShortcutActivator, Intent>{
      for (final AppKey key in keys.keys)
        for (final SingleActivator activator in key.activators) activator: _KeyIntent(key),
    },
    child: Actions(
      actions: <Type, Action<Intent>>{_KeyIntent: _KeyActions(keys)},
      child: FocusScope(autofocus: true, child: child),
    ),
  );
}

/// Hat ein Textfeld den Fokus?  WHY: dort gewinnt dessen eigenes Rückgängig (UX K3).
bool _inTextField() =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() !=
    null;

/// Tasten der ganzen App, einmal über dem Navigator (`MaterialApp.builder`): Esc verlässt die
/// oberste Ebene, Cmd/Ctrl+, öffnet die Einstellungen, Cmd/Ctrl+Z nimmt die angezeigte
/// Rückgängig-Meldung zurück (UX L1, L2, K3, K8, D1).
/// ux-regel: L1
/// WHY über dem Navigator statt je Seite: jeder Fokus (Feld, Seite, Dialog) liegt darunter, also
/// wirken die Tasten überall.  `maybePop` schließt die oberste Route (Dialog, Blatt, Menü, Seite)
/// und hält sich an `PopScope` wie die Zurück-Taste; auf dem Startbildschirm tut es nichts.
class AppKeys extends StatelessWidget {
  const AppKeys({
    required this.navigator,
    required this.onSettings,
    required this.undo,
    required this.child,
    super.key,
  });

  final GlobalKey<NavigatorState> navigator;
  final VoidCallback onSettings;
  final UndoQueue undo;
  final Widget? child;

  @override
  Widget build(BuildContext context) => KeyScope(
    keys: <AppKey, KeyAction>{
      AppKey.leave: KeyAction(() => navigator.currentState?.maybePop().ignore()),
      AppKey.settings: KeyAction(onSettings),
      AppKey.undo: KeyAction(undo.undoLatest, enabled: () => undo.canUndo && !_inTextField()),
    },
    child: child ?? const SizedBox.shrink(),
  );
}

/// Liegt der Fokus auf keinem Bedienelement außer einem Textfeld?  WHY: Enter auf einem fokussierten
/// Knopf drückt diesen Knopf, nicht den Hauptknopf des Formulars.
bool _enterIsFree() {
  final FocusNode? focus = FocusManager.instance.primaryFocus;
  return focus == null || focus is FocusScopeNode || _inTextField();
}

/// Tasten eines Formulars (UX K4, L4): [submitKey] löst [submit] aus – dieselbe Freigabe wie der
/// Hauptknopf (`null` = gesperrt, die Taste geht dann weiter); Esc löst [cancel] aus.
/// WHY eigener Bereich: er liegt unter `AppKeys`; ohne [cancel] verlässt Esc die Seite wie sonst.
class FormKeys extends StatelessWidget {
  const FormKeys({
    required this.submit,
    required this.submitKey,
    required this.child,
    this.cancel,
    super.key,
  });

  final VoidCallback? submit;

  /// [AppKey.confirm] (kleines Formular) oder [AppKey.save] (größeres).
  final AppKey submitKey;
  final VoidCallback? cancel;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final VoidCallback? submit = this.submit;
    final VoidCallback? cancel = this.cancel;
    return KeyScope(
      keys: <AppKey, KeyAction>{
        submitKey: KeyAction(
          () => submit?.call(),
          enabled: () => submit != null && (submitKey != AppKey.confirm || _enterIsFree()),
        ),
        if (cancel != null) AppKey.leave: KeyAction(cancel),
      },
      child: child,
    );
  }
}
