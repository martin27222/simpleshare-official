// WHAT: Rückgängig statt Nachfrage (UX D1): eine Aktion wird sofort ausgeblendet, eine Leiste bietet 5 s lang „Rückgängig", erst danach läuft sie.  Cmd/Ctrl+Z wirkt wie der Knopf (`AppKeys`).
// WHY: eine Stelle über dem Navigator: die Ausführung überdauert die Seite, auf der sie begann.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/keys.dart';

class _Pending {
  _Pending(this.bar, this.timer, this.start, this.run);

  final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar;
  final Timer timer;

  /// Führt die Aktion aus (mit Fehlermeldung über die Leiste).
  final Future<void> Function() start;

  /// Die Aktion allein (ohne Leiste), für das Ende der App.
  final Future<void> Function() run;
  bool barOpen = true;

  /// Läuft schon; Rückgängig geht dann nicht mehr.
  bool committing = false;
}

/// Wartende Aktionen, je über einen Schlüssel (z. B. `block:<Geräte-Id>`).
class UndoQueue extends ChangeNotifier {
  /// WHY Map in Einfügereihenfolge: Cmd/Ctrl+Z nimmt die zuletzt gezeigte zurück.
  final Map<String, _Pending> _pending = <String, _Pending>{};

  /// Wartet [key] noch?  Bildschirme blenden den Eintrag dann aus.
  bool isPending(String key) => _pending.containsKey(key);

  /// WHY höchstens eine: [schedule] führt eine vorige wartende Aktion sofort aus.
  _Pending? get _waiting => _pending.values.where((_Pending p) => !p.committing).lastOrNull;

  bool get canUndo => _waiting != null;

  /// Zeigt [message] mit „Rückgängig" und führt [run] nach [config.undoDelay] aus.
  /// Ein zweiter Aufruf mit demselben [key], solange er wartet, tut nichts.
  void schedule(
    BuildContext context, {
    required String key,
    required String message,
    required Future<void> Function() run,
  }) {
    if (_pending.containsKey(key)) {
      return;
    }
    // WHY sofort ausführen: ihre Leiste weicht der neuen; eine unsichtbar wartende Aktion ließe
    // sich am Handy (ohne Cmd/Ctrl+Z) nicht mehr zurücknehmen.
    commitAll();
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Strings s = stringsOf(context);
    final String flow = context.widget.runtimeType.toString();
    // WHY sofort statt in der Warteschlange: die 5 s zählen ab jetzt, die Leiste muss sie zeigen.
    messenger.removeCurrentSnackBar();
    final ScaffoldFeatureController<SnackBar, SnackBarClosedReason> bar = messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: config.undoDelay,
        // WHY: mit Knopf bliebe die Leiste sonst stehen, bis jemand sie schließt.
        persist: false,
        action: SnackBarAction(
          label: withKey(s.undo, AppKey.undo, Theme.of(context).platform),
          onPressed: () => undo(key),
        ),
      ),
    );
    final _Pending pending = _Pending(
      bar,
      Timer(config.undoDelay, () => unawaited(_commit(key))),
      () => runShownBy(messenger, s, flow, run),
      run,
    );
    unawaited(bar.closed.then((_) => pending.barOpen = false));
    _pending[key] = pending;
    notifyListeners();
  }

  /// Nimmt die zuletzt gezeigte wartende Aktion zurück (Cmd/Ctrl+Z).
  void undoLatest() {
    final String? key = _pending.entries
        .where((MapEntry<String, _Pending> e) => !e.value.committing)
        .lastOrNull
        ?.key;
    if (key != null) {
      undo(key);
    }
  }

  void undo(String key) {
    final _Pending? pending = _pending[key];
    if (pending == null || pending.committing) {
      return;
    }
    _pending.remove(key);
    pending.timer.cancel();
    _close(pending);
    notifyListeners();
  }

  /// Alle wartenden Aktionen jetzt ausführen: neue Aktion, App geht in den Hintergrund oder
  /// endet.  WHY: „gesperrt" bzw. „widerrufen" wurde schon gemeldet; endete die App in der Frist,
  /// bliebe ein Link sonst still gültig (Datenschutz).
  void commitAll() {
    for (final String key in _pending.keys.toList()) {
      unawaited(_commit(key));
    }
  }

  /// WHY erst nach der Aktion aus der Liste: der Eintrag bleibt ausgeblendet, bis die Aktion ihn
  /// wirklich entfernt hat; scheitert sie, erscheint er wieder (mit Fehlermeldung).
  Future<void> _commit(String key) async {
    final _Pending? pending = _pending[key];
    if (pending == null || pending.committing) {
      return;
    }
    pending.committing = true;
    pending.timer.cancel();
    _close(pending);
    notifyListeners();
    try {
      await pending.start();
    } finally {
      _pending.remove(key);
      notifyListeners();
    }
  }

  /// WHY nur, solange offen: `close` einer schon geschlossenen Leiste träfe die nächste.
  void _close(_Pending pending) {
    if (pending.barOpen) {
      pending.barOpen = false;
      pending.bar.close();
    }
  }

  @override
  void dispose() {
    // WHY ohne Leiste und ohne Neuzeichnen: danach gibt es beides nicht mehr.
    for (final _Pending pending in _pending.values.where((_Pending p) => !p.committing)) {
      pending.timer.cancel();
      unawaited(
        pending.run().then<void>(
          (_) {},
          onError: (Object e, StackTrace stack) => ErrorLog.record(e, stack, flow: 'rückgängig'),
        ),
      );
    }
    _pending.clear();
    super.dispose();
  }
}

/// Macht die [UndoQueue] unter dem Navigator erreichbar; wer [of] ruft, baut bei Änderung neu.
class UndoScope extends InheritedNotifier<UndoQueue> {
  const UndoScope({required UndoQueue queue, required super.child, super.key})
    : super(notifier: queue);

  static UndoQueue of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UndoScope>()!.notifier!;
}
