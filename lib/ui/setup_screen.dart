// WHAT: Einrichtung (PLAN §5.1, §5.2): Zugang eintragen, dann Gruppe anlegen (Code einmal zeigen) oder beitreten (Code eingeben, Geräteliste bestätigen).
// WHY: ein Bildschirm mit Schritten: jeder Schritt braucht die Eingaben des vorigen.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/group/group_setup.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/account_fields.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/keys.dart';
import 'package:simpleshare/ui/problems.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';

/// WHY Wahl zuerst: wer nur mit Freunden teilt, soll keine WebDAV-Begriffe sehen (Plan F_freunde E2).
enum _Step { choose, local, account, joinCode, joinConfirm }

/// Ein Schritt: Inhalt, Hauptknopf mit Taste, ggf. Abbrechen (UX K4, L4).
/// WHY ein Objekt: Knopf und Taste lesen dieselbe Freigabe ([submit] `null` = gesperrt).
class _StepForm {
  const _StepForm({
    required this.body,
    required this.submitLabel,
    required this.submit,
    this.submitKey = AppKey.confirm,
    this.more = const <Widget>[],
    this.cancel,
    this.cancelLabel,
  });

  final List<Widget> body;

  /// `null` = kein Hauptknopf (Wahl-Schritt).
  final String? submitLabel;
  final VoidCallback? submit;
  final AppKey submitKey;

  /// Weitere Knöpfe neben dem Hauptknopf.
  final List<Widget> more;

  /// Gesperrt = `null`, wie [submit].
  final VoidCallback? cancel;

  /// `null` = kein Abbrechen (erster Schritt und Code: davor gibt es nichts).
  final String? cancelLabel;
}

class SetupScreen extends StatefulWidget {
  const SetupScreen({required this.controller, super.key});

  final AppController controller;

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final GlobalKey<FormState> _form = GlobalKey<FormState>();
  final GlobalKey<FormState> _localForm = GlobalKey<FormState>();
  final AccountInput _input = AccountInput(url: Uri.parse(config.defaultWebDavUrl));
  final TextEditingController _name = TextEditingController();
  final TextEditingController _code = TextEditingController();

  _Step _step = _Step.choose;
  JoinPreview? _preview;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.controller.platform.deviceName().then((String name) {
      if (mounted && _name.text.isEmpty) {
        _name.text = name;
      }
    }, onError: (Object e) => Log.d('ui', 'Gerätename nicht lesbar: $e'));
  }

  @override
  void dispose() {
    _input.dispose();
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  WebDavAccount get _account => _input.account;

  /// Führt einen Schritt aus; solange sind die Knöpfe gesperrt, ein Fehler steht danach im Bild.
  Future<void> _run(Future<void> Function() work) async {
    final Strings s = stringsOf(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on Exception catch (e, stack) {
      _error = problemText(s, e, stack, flow: 'einrichtung');
    }
    if (mounted) {
      setState(() => _busy = false);
    }
  }

  bool get _accountValid => _form.currentState?.validate() ?? false;

  Future<void> _create() async {
    if (_accountValid) {
      await _run(
        () => widget.controller.createGroup(account: _account, deviceName: _name.text.trim()),
      );
    }
  }

  Future<void> _createLocal() async {
    if (_localForm.currentState?.validate() ?? false) {
      await _run(() => widget.controller.createLocalGroup(deviceName: _name.text.trim()));
    }
  }

  void _go(_Step step) => setState(() {
    _error = null;
    _step = step;
  });

  Future<void> _checkCode() => _run(() async {
    _preview = await widget.controller.beginJoin(account: _account, code: _code.text);
    _step = _Step.joinConfirm;
  });

  Future<void> _join() =>
      _run(() => widget.controller.completeJoin(preview: _preview!, deviceName: _name.text.trim()));

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final String? freshCode = widget.controller.freshCode;
    final _StepForm form = freshCode != null
        ? _codeStep(s, freshCode)
        : switch (_step) {
            _Step.choose => _chooseStep(s),
            _Step.local => _localStep(s),
            _Step.account => _accountStep(s),
            _Step.joinCode => _joinCodeStep(s),
            _Step.joinConfirm => _joinConfirmStep(s, _preview!),
          };
    return Scaffold(
      appBar: ScreenBar(title: Text(s.setupTitle)),
      body: FormKeys(
        submit: form.submit,
        submitKey: form.submitKey,
        cancel: form.cancel,
        child: PageBody(
          children: <Widget>[
            ...form.body,
            const SizedBox(height: Gap.l),
            ButtonRow(
              children: <Widget>[
                if (form.submitLabel case final String label)
                  keyTooltip(
                    context,
                    label,
                    form.submitKey,
                    FilledButton(onPressed: form.submit, child: Text(label)),
                  ),
                ...form.more,
                if (form.cancelLabel case final String label)
                  keyTooltip(
                    context,
                    label,
                    AppKey.leave,
                    TextButton(onPressed: form.cancel, child: Text(label)),
                  ),
              ],
            ),
            if (_busy)
              const Padding(padding: EdgeInsets.all(Gap.m), child: LinearProgressIndicator()),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: Gap.m),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        ),
      ),
    );
  }

  /// Zurück zur Wahl des Wegs (Abbrechen, Esc).
  VoidCallback? get _toChoose => _busy ? null : () => _go(_Step.choose);

  /// WHY ohne Hauptknopf: zwei gleichwertige Wege, jeder mit eigener Erklärung darunter.
  _StepForm _chooseStep(Strings s) => _StepForm(
    body: <Widget>[
      Text(s.setupChoose, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: Gap.l),
      FilledButton(onPressed: () => _go(_Step.local), child: Text(s.setupLocal)),
      const SizedBox(height: Gap.xs),
      Text(s.setupLocalHint),
      const SizedBox(height: Gap.l),
      OutlinedButton(onPressed: () => _go(_Step.account), child: Text(s.setupWithServer)),
      const SizedBox(height: Gap.xs),
      Text(s.setupWithServerHint),
    ],
    submitLabel: null,
    submit: null,
  );

  _StepForm _localStep(Strings s) => _StepForm(
    body: <Widget>[
      Form(
        key: _localForm,
        child: TextFormField(
          controller: _name,
          decoration: InputDecoration(labelText: s.deviceNameLabel),
          validator: (String? v) => requiredField(s, v),
        ),
      ),
    ],
    submitLabel: s.setupLocalStart,
    submit: _busy ? null : _createLocal,
    cancel: _toChoose,
    cancelLabel: s.back,
  );

  /// Zurück zum ersten Schritt (Abbrechen, Esc).
  VoidCallback? get _toAccount => _busy ? null : () => setState(() => _step = _Step.account);

  _StepForm _accountStep(Strings s) => _StepForm(
    body: <Widget>[
      Text(s.setupIntro),
      const SizedBox(height: Gap.m),
      Form(
        key: _form,
        child: Column(
          children: <Widget>[
            AccountFields(input: _input),
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: s.deviceNameLabel),
              validator: (String? v) => requiredField(s, v),
            ),
          ],
        ),
      ),
    ],
    submitLabel: s.joinGroup,
    // WHY Cmd/Ctrl+Enter: mehrere Felder (UX K4); Enter bleibt dem Wechsel zwischen Feldern.
    submitKey: AppKey.save,
    submit: _busy
        ? null
        : () {
            if (_accountValid) {
              setState(() {
                _error = null;
                _step = _Step.joinCode;
              });
            }
          },
    more: <Widget>[OutlinedButton(onPressed: _busy ? null : _create, child: Text(s.createGroup))],
    cancel: _toChoose,
    cancelLabel: s.back,
  );

  _StepForm _codeStep(Strings s, String code) => _StepForm(
    body: <Widget>[
      Text(s.codeTitle, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: Gap.m),
      SelectableText(code, style: codeStyle(context)),
      const SizedBox(height: Gap.m),
      Text(s.codeExplain),
    ],
    submitLabel: s.codeNoted,
    submit: _busy ? null : () => _run(widget.controller.codeNoted),
  );

  _StepForm _joinCodeStep(Strings s) => _StepForm(
    body: <Widget>[
      TextField(
        controller: _code,
        decoration: InputDecoration(labelText: s.joinCodeLabel, helperText: s.joinCodeHint),
        autocorrect: false,
        enableSuggestions: false,
        maxLines: 2,
      ),
    ],
    submitLabel: s.checkCode,
    submit: _busy ? null : _checkCode,
    cancel: _toAccount,
    cancelLabel: s.back,
  );

  _StepForm _joinConfirmStep(Strings s, JoinPreview preview) => _StepForm(
    body: <Widget>[
      Text(s.joinConfirmTitle, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: Gap.s),
      Text(s.joinConfirmExplain),
      const SizedBox(height: Gap.s),
      if (preview.trusted.isEmpty && preview.pending.isEmpty) Text(s.joinNoDevices),
      for (final DeviceRecord device in preview.trusted) _deviceTile(s, device, pending: false),
      for (final DeviceRecord device in preview.pending) _deviceTile(s, device, pending: true),
    ],
    submitLabel: s.joinConfirm,
    submit: _busy ? null : _join,
    cancel: _toAccount,
    cancelLabel: s.cancel,
  );

  Widget _deviceTile(Strings s, DeviceRecord device, {required bool pending}) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(pending ? Icons.hourglass_empty : Icons.devices),
    title: Text(device.name),
    subtitle: Text(
      '${s.platformName(device.platform)}${pending ? ' · ${s.pendingDevices}' : ''}\n'
      '${s.checkCodeLabel}: ${verificationCode(device.publicKey)}',
    ),
    isThreeLine: true,
  );
}
