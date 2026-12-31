// WHAT: Unterer Teil der Einstellungen: Abschnitt „Fehler“ (Fehlerprotokoll + Debug-Log, UX E4), Port, Krypto, Version, Lizenzen.
// WHY: eigene Datei: die Einstellungen sind schon über 400 Zeilen; beide Protokolle sehen gleich aus und teilen eine Zeile.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/debug_log.dart';
import 'package:simpleshare/core/errors/logs.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/undo.dart';

/// Zustand des Debug-Logs als Text; [until] `null` = aus.  „morgen", wenn das Ende nicht heute ist.
String debugLogStateText(Strings s, DateTime? until, DateTime now) {
  if (until == null) {
    return s.debugLogState(on: false, tomorrow: false, clock: '');
  }
  final DateTime end = until.toLocal();
  final DateTime today = now.toLocal();
  final bool sameDay = end.year == today.year && end.month == today.month && end.day == today.day;
  final String clock = formatTime(end, now: end); // WHY now: end → immer nur die Uhrzeit
  return s.debugLogState(on: true, tomorrow: !sameDay, clock: clock);
}

const String _clearErrorsKey = 'clear-error-log';
const String _clearDebugKey = 'clear-debug-log';

/// Unterer Teil der Einstellungen ab dem Abschnitt „Fehler“.
class SettingsInfo extends StatefulWidget {
  const SettingsInfo({required this.controller, required this.fastCrypto, super.key});

  final AppController controller;
  final bool fastCrypto;

  @override
  State<SettingsInfo> createState() => _SettingsInfoState();
}

class _SettingsInfoState extends State<SettingsInfo> {
  AppController get _c => widget.controller;

  Future<void> _copy(String body) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final Strings s = stringsOf(context);
    await _c.platform.setClipboardText(
      logReport(body, version: config.appVersion, device: _c.platform.kind),
    );
    messenger.showSnackBar(SnackBar(content: Text(s.logCopied)));
  }

  /// Leeren mit Rückgängig (UX D1): erst nach [config.undoDelay] wirklich gelöscht.
  void _clear(String key, String title, Future<void> Function() clear) =>
      UndoScope.of(context).schedule(
        context,
        key: key,
        message: stringsOf(context).logCleared(title),
        run: () async {
          await clear();
          if (mounted) {
            setState(() {});
          }
        },
      );

  void _switchDebug(bool on) => runShown(context, () async {
    await (on ? DebugLog.start() : DebugLog.stop());
    if (mounted) {
      setState(() {});
    }
  });

  Widget _row({
    required String title,
    required String state,
    required VoidCallback onCopy,
    required VoidCallback onClear,
    Widget? toggle,
  }) {
    final Strings s = stringsOf(context);
    return ChoiceTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(state),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextButton(onPressed: onCopy, child: Text(s.copy)),
          TextButton(onPressed: onClear, child: Text(s.logClear)),
          ?toggle,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final UndoQueue undo = UndoScope.of(context);
    final DateTime? until = DebugLog.until;
    final int errors = undo.isPending(_clearErrorsKey) ? 0 : ErrorLog.entries.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: SectionTitle(s.errorsSection)),
            IconButton(
              tooltip: s.logsInfoTitle,
              icon: const Icon(Icons.info_outline),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (BuildContext context) => AlertDialog(
                  title: Text(s.logsInfoTitle),
                  content: SingleChildScrollView(child: Text(s.logsInfo)),
                  actions: <Widget>[
                    TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.ok)),
                  ],
                ),
              ),
            ),
          ],
        ),
        _row(
          title: s.errorLogTitle,
          state: s.errorLogState(errors),
          onCopy: () => runShown(context, () => _copy(ErrorLog.export())),
          onClear: () => _clear(_clearErrorsKey, s.errorLogTitle, ErrorLog.clear),
        ),
        _row(
          title: s.debugLogTitle,
          state: debugLogStateText(s, until, DateTime.now()),
          onCopy: () => runShown(context, () async => _copy(await DebugLog.export())),
          onClear: () => _clear(_clearDebugKey, s.debugLogTitle, DebugLog.clear),
          toggle: Switch(value: until != null, onChanged: _switchDebug),
        ),
        const Divider(),
        Text(s.receivePort(_c.node.receivePort)),
        Text(s.fastCrypto(active: widget.fastCrypto)),
        Text(s.version(config.appVersion.isEmpty ? null : config.appVersion)),
        // Letzter Eintrag der Einstellungen (UX S2, Test in app_test.dart).
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(s.licenses),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => openScreen<void>(
            context,
            (_) => LicensePage(
              applicationName: s.appName,
              applicationVersion: config.appVersion.isEmpty ? null : config.appVersion,
            ),
          ),
        ),
      ],
    );
  }
}
