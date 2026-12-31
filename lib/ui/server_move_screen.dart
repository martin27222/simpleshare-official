// WHAT: Server-Umzug (PLAN D41): Gruppe auf einen anderen WebDAV-Server umziehen oder einem Umzug folgen, den ein anderes Gerät angekündigt hat.
// WHY: ein Bildschirm für beides: gleiche Eingabe (Login des neuen Servers), nur der Ablauf dahinter unterscheidet sich.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/account_fields.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/keys.dart';
import 'package:simpleshare/ui/problems.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';

class ServerMoveScreen extends StatefulWidget {
  /// [announced] = Ziel aus dem Hinweis eines anderen Geräts (folgen); `null` = selbst umziehen.
  const ServerMoveScreen({required this.controller, this.announced, super.key});

  final AppController controller;
  final Uri? announced;

  @override
  State<ServerMoveScreen> createState() => _ServerMoveScreenState();
}

class _ServerMoveScreenState extends State<ServerMoveScreen> {
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  late final AccountInput _input = AccountInput(url: widget.announced ?? Uri());
  bool _busy = false;
  String? _error;

  bool get _follow => widget.announced != null;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _run(Strings s) async {
    if (!(_form.currentState?.validate() ?? false)) {
      return;
    }
    final WebDavAccount target = _input.account;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await (_follow
          ? widget.controller.followServerMove(target)
          : widget.controller.moveServer(target));
      messenger.showSnackBar(SnackBar(content: Text(s.moveDone(target.baseUrl.host))));
      // WHY prüfen: „Zurück" ist gesperrt, aber der Bildschirm kann trotzdem verschwinden;
      // dann träfe `pop` einen anderen.
      if (mounted) {
        navigator.pop();
      }
      return;
    } on Exception catch (e, stack) {
      _error = problemText(s, e, stack, flow: 'server-umzug');
    }
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final Uri? announced = widget.announced;
    final String start = _follow ? s.followStart : s.moveStart;
    // WHY eine Variable: Knopf und Cmd/Ctrl+Enter haben dieselbe Freigabe (UX K4).
    final VoidCallback? submit = _busy ? null : () => _run(s);
    // WHY gesperrt während des Umzugs: der Ablauf schließt den Bildschirm am Ende selbst.
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: ScreenBar(title: Text(_follow ? s.followTitle : s.moveServer)),
        body: FormKeys(
          submit: submit,
          submitKey: AppKey.save,
          child: PageBody(
            children: <Widget>[
              Text(announced == null ? s.moveExplain : s.followExplain(announced.host)),
              const SizedBox(height: Gap.m),
              Form(
                key: _form,
                child: AccountFields(input: _input),
              ),
              const SizedBox(height: Gap.l),
              ButtonRow(
                children: <Widget>[
                  keyTooltip(
                    context,
                    start,
                    AppKey.save,
                    FilledButton(onPressed: submit, child: Text(start)),
                  ),
                  // WHY maybePop: dieselbe Regel wie Esc und Zurück (gesperrt, solange es läuft).
                  keyTooltip(
                    context,
                    s.cancel,
                    AppKey.leave,
                    TextButton(
                      onPressed: _busy ? null : () => Navigator.of(context).maybePop(),
                      child: Text(s.cancel),
                    ),
                  ),
                ],
              ),
              if (_busy)
                const Padding(padding: EdgeInsets.all(Gap.m), child: LinearProgressIndicator()),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.m),
                  child: Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
