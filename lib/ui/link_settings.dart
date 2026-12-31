// WHAT: Einstellungen „Link für andere" (PLAN_PUBLIC_LINKS L1, L2, L11); Adresse und Ordner erst nach erfolgreicher Prüfung speichern.
// WHY: eine falsche Adresse fiele sonst erst auf, wenn ein Empfänger den Link nicht öffnen kann.
// Gespeichert wird beim Verlassen des Abschnitts oder der Seite und per Cmd/Ctrl+Enter (UX L3, S1).

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/publiclink/link_format.dart';
import 'package:simpleshare/core/publiclink/link_publisher.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/account_fields.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/keys.dart';
import 'package:simpleshare/ui/theme.dart';

class LinkSettingsSection extends StatefulWidget {
  const LinkSettingsSection({required this.controller, super.key});

  final AppController controller;

  @override
  State<LinkSettingsSection> createState() => _LinkSettingsSectionState();
}

class _LinkSettingsSectionState extends State<LinkSettingsSection>
    with AutomaticKeepAliveClientMixin<LinkSettingsSection> {
  late final AppSettings _initial = widget.controller.node.settings;
  late final TextEditingController _base = TextEditingController(
    text: _initial.linkPublicBase ?? '',
  );
  late final TextEditingController _dir = TextEditingController(text: _initial.linkUploadDir);
  final AccountInput _account = AccountInput(url: Uri());
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  String? _baseError;
  String? _dirError;
  String? _result;

  /// Zuletzt gespeicherte Eingaben; `null`, bis das Konto gelesen ist (davor ist nichts geändert).
  List<String>? _saved;
  bool _saving = false;

  /// Eingaben des letzten gescheiterten Versuchs.  WHY: Verlassen ohne neue Änderung versucht es
  /// nicht noch einmal (keine Falle, kein Upload bei jedem Fokuswechsel, L3).
  List<String>? _failed;

  /// WHY: die Einstellungen sind eine Liste, die Weggescrolltes abbaut; Ungespeichertes ginge so
  /// still verloren.
  @override
  bool get wantKeepAlive => _dirty || _saving;

  List<TextEditingController> get _fields => <TextEditingController>[
    _account.url,
    _account.user,
    _account.password,
    _base,
    _dir,
  ];

  List<String> get _texts => _fields.map((TextEditingController c) => c.text).toList();

  /// Getippter Text, der noch nicht gespeichert ist.  WHY Vergleich statt „wurde getippt": eine
  /// Eingabe, die zum alten Stand zurückkehrt, ist keine Änderung (L3).
  bool get _dirty => _saved != null && !listEquals(_texts, _saved);

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _controller.linkAccount().then(
      (WebDavAccount account) {
        if (mounted) {
          _account.url.text = account.baseUrl.toString();
          _account.user.text = account.user;
          _account.password.text = account.password;
          setState(() => _saved = _texts);
        }
      },
      onError: (Object e, StackTrace stack) {
        ErrorLog.record(e, stack, flow: 'link-konto');
        // WHY trotzdem freigeben: sonst ließe sich ein neues Konto gar nicht speichern.
        if (mounted) {
          setState(() => _saved = _texts);
        }
      },
    );
    for (final TextEditingController field in _fields) {
      field.addListener(_onEdit);
    }
  }

  /// Knopf „Speichern / Gespeichert" folgt dem Tippen.
  void _onEdit() {
    setState(() {});
    updateKeepAlive();
  }

  @override
  void dispose() {
    for (final TextEditingController field in _fields) {
      field.removeListener(_onEdit);
    }
    _base.dispose();
    _dir.dispose();
    _account.dispose();
    super.dispose();
  }

  /// Beim Verlassen (Abschnitt, Seite) bzw. Cmd/Ctrl+Enter: nur, wenn etwas geändert ist.
  /// WHY kein zweiter Lauf: ein laufendes Speichern nimmt den Stand vom Beginn; was danach getippt
  /// wurde, bleibt „ungespeichert" und geht beim nächsten Verlassen mit.
  void _saveIfDirty(Strings s) {
    if (_dirty && !_saving && !listEquals(_texts, _failed)) {
      runShown(context, () => _check(s));
    }
  }

  /// Eingaben prüfen → Probe-Upload → nur bei Erfolg speichern.
  Future<void> _check(Strings s) async {
    // WHY: beim Server-Umzug startet der Knoten neu; dann gibt es nichts zu speichern (README.md § Pitfalls).
    if (_controller.phase != AppPhase.ready) {
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    // WHY vorher lesen: gespeichert wird genau dieser Stand, auch wenn weiter getippt wird.
    final List<String> texts = _texts;
    final Uri? base = _parse(() => parsePublicBase(_base.text));
    final String? dir = _parse(() => checkLinkUploadDir(_dir.text));
    setState(() {
      _baseError = base == null ? s.linkAddressInvalid : null;
      _dirError = dir == null ? s.linkDirInvalid : null;
      _result = null;
    });
    final bool accountValid = _form.currentState?.validate() ?? false;
    if (base == null || dir == null || !accountValid) {
      _failed = texts;
      // WHY Leiste nur nach dem Schließen der Seite: sonst steht die Meldung schon am Feld.
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) {
        messenger.showSnackBar(SnackBar(content: Text(s.linkNotSaved)));
      }
      return;
    }
    final AppSettings candidate = _controller.node.settings.copyWith(
      linkPublicBase: () => base.toString(),
      linkUploadDir: dir,
    );
    final WebDavAccount account = _account.account;
    setState(() => _saving = true);
    try {
      final LinkProbe probe = await _controller.probeLinkSettings(candidate, account);
      if (probe == LinkProbe.ok) {
        await _controller.setLinkAccount(account);
        await _controller.updateSettings(candidate);
        _saved = texts;
        _failed = null;
      } else {
        _failed = texts;
      }
      if (mounted) {
        setState(() => _result = s.linkProbe(probe));
      } else if (probe != LinkProbe.ok) {
        messenger.showSnackBar(SnackBar(content: Text(s.linkProbe(probe))));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        updateKeepAlive();
      }
    }
  }

  static T? _parse<T>(T Function() parse) {
    try {
      return parse();
    } on FormatException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final AppSettings settings = _controller.node.settings;
    void save(AppSettings next) => runShown(context, () => _controller.updateSettings(next));
    final String? result = _result;
    // WHY eine Variable: Knopf und Cmd/Ctrl+Enter haben dieselbe Freigabe (UX K4, S1).
    super.build(context);
    // WHY Knopf und Taste ohne die Sperre nach Fehlschlag: ausdrücklich gewünscht = neuer Versuch.
    final VoidCallback? submit = _dirty && !_saving
        ? () => runShown(context, () => _check(s))
        : null;
    // WHY Focus um den Abschnitt: Wechsel zwischen seinen Feldern ist kein Verlassen; erst wenn
    // der Fokus ganz hinausgeht (anderes Feld, Seite zu), wird gespeichert (S1, L3).
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (bool inside) {
        if (!inside) {
          _saveIfDirty(s);
        }
      },
      child: FormKeys(
        submit: submit,
        submitKey: AppKey.save,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SectionTitle(s.linkSection),
            Text(s.linkAccountHint),
            Form(
              key: _form,
              child: AccountFields(input: _account),
            ),
            const SizedBox(height: Gap.s),
            TextField(
              controller: _base,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: s.linkPublicBase,
                helperText: s.linkPublicBaseHint,
                helperMaxLines: 2,
                errorText: _baseError,
              ),
            ),
            const SizedBox(height: Gap.s),
            TextField(
              controller: _dir,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: s.linkUploadDir,
                helperText: s.linkUploadDirHint,
                errorText: _dirError,
              ),
            ),
            const SizedBox(height: Gap.s),
            Wrap(
              spacing: Gap.s,
              children: <Widget>[
                // „Speichern" nur mit ungespeichertem Text, sonst grau „Gespeichert" (UX S1).
                keyTooltip(
                  context,
                  s.settingsSave,
                  AppKey.save,
                  FilledButton.tonal(
                    key: const ValueKey<String>('link-save'),
                    onPressed: submit,
                    child: Text(switch ((_saving, _dirty)) {
                      (true, _) => s.settingsSaving,
                      (false, true) => s.settingsSave,
                      (false, false) => s.settingsSaved,
                    }),
                  ),
                ),
                if (settings.linkPublicBase != null)
                  TextButton(
                    onPressed: () => save(settings.copyWith(linkPublicBase: () => null)),
                    child: Text(s.linkOff),
                  ),
              ],
            ),
            if (result != null) Text(result),
            ChoiceTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.linkTtl),
              trailing: DropdownButton<int>(
                value: settings.linkTtlDays,
                items: <DropdownMenuItem<int>>[
                  for (final int d in config.linkTtlDays)
                    DropdownMenuItem<int>(value: d, child: Text(s.days(d))),
                ],
                onChanged: (int? d) => d == null ? null : save(settings.copyWith(linkTtlDays: d)),
              ),
            ),
            ChoiceTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.linkWarn),
              trailing: DropdownButton<int>(
                value: settings.linkWarnBytes,
                items: <DropdownMenuItem<int>>[
                  for (final int b in config.linkWarnBytesChoices)
                    DropdownMenuItem<int>(value: b, child: Text(s.bytes(b))),
                ],
                onChanged: (int? b) => b == null ? null : save(settings.copyWith(linkWarnBytes: b)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
