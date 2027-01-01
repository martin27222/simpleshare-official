// WHAT: Wurzel der Oberfläche: wählt den Bildschirm nach dem Stand der Ablaufsteuerung, zeigt deren Rückmeldungen und öffnet die Empfängerliste, sobald etwas auf einen Empfänger wartet.
// WHY: hier und nicht im Startbildschirm: Geteiltes kann eintreffen, während ein anderer Bildschirm offen ist.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/platform_caps.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/browser_screen.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/devices_screen.dart';
import 'package:simpleshare/ui/home_screen.dart';
import 'package:simpleshare/ui/keys.dart';
import 'package:simpleshare/ui/links_screen.dart';
import 'package:simpleshare/ui/place_sheet.dart';
import 'package:simpleshare/ui/recipients_sheet.dart';
import 'package:simpleshare/ui/settings_screen.dart';
import 'package:simpleshare/ui/setup_screen.dart';
import 'package:simpleshare/ui/theme.dart';
import 'package:simpleshare/ui/undo.dart';

/// Sichtbar oder nur kurz verdeckt (z. B. Systemdialog) zählt als „App offen" (PLAN D11, D27).
bool isAppOpen(AppLifecycleState? state) =>
    state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

class SimpleShareApp extends StatefulWidget {
  const SimpleShareApp({required this.controller, required this.fastCrypto, super.key});

  final AppController controller;

  /// Rechnet die Krypto des Systems (PLAN R5)?  Nur zur Anzeige.
  final bool fastCrypto;

  @override
  State<SimpleShareApp> createState() => _SimpleShareAppState();
}

class _SimpleShareAppState extends State<SimpleShareApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldMessengerState> _messenger = GlobalKey<ScaffoldMessengerState>();
  final UndoQueue _undo = UndoQueue();
  late final StreamSubscription<UiMessage> _messages;
  bool _sheetOpen = false;
  bool _placeOpen = false;
  bool _acceptOpen = false;

  AppController get _controller => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _messages = _controller.messages.listen(_onMessage);
    _controller.addListener(_onChange);
    _setOpen(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onChange);
    unawaited(_messages.cancel());
    _undo.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _setOpen(state);
    // WHY: im Hintergrund kann das System die App jederzeit beenden (UX D1, `commitAll`).
    if (!isAppOpen(state)) {
      _undo.commitAll();
    }
  }

  void _setOpen(AppLifecycleState? state) => unawaited(
    _controller
        .setAppOpen(isAppOpen(state))
        .then<void>((_) {}, onError: (Object e) => Log.d('ui', 'setAppOpen gescheitert: $e')),
  );

  void _onChange() {
    if (_controller.pendingSend != null && !_sheetOpen) {
      // WHY nach dem Bild: beim Start über den Teilen-Dialog gibt es den Navigator noch nicht.
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_showRecipients()));
    }
  }

  Future<void> _showRecipients() async {
    final BuildContext? context = _navigator.currentContext;
    if (context == null || _sheetOpen || _controller.pendingSend == null) {
      return;
    }
    _sheetOpen = true;
    final RecipientPick? pick = await showModalBottomSheet<RecipientPick>(
      context: context,
      showDragHandle: true,
      builder: (_) => RecipientsSheet(controller: _controller),
    );
    _sheetOpen = false;
    if (!context.mounted) {
      return;
    }
    runShown(
      context,
      () => switch (pick) {
        null => _controller.cancelSend(),
        PickTarget(:final SendTarget target, :final bool zip) => _controller.chooseRecipient(
          target,
          zip: zip,
        ),
        PickLink(:final bool zip) => _controller.shareAsLink(zip: zip),
        PickBrowser(:final bool zip) => Future<void>.sync(
          () => openBrowserExchange(context, _controller, () => _controller.browserSend(zip: zip)),
        ),
      },
    );
  }

  // regel-ok: komplexitaet flacher switch je Meldungsart (sealed UiMessage), keine Verschachtelung
  void _onMessage(UiMessage message) {
    final BuildContext? context = _navigator.currentContext;
    if (context == null) {
      return;
    }
    final Strings s = stringsOf(context);
    void say(String text) => _messenger.currentState?.showSnackBar(SnackBar(content: Text(text)));
    switch (message) {
      case ShowDevices():
        openDevices(context, _controller);
      case ChoosePlace(:final String itemId):
        _askPlace(context, itemId);
      // WHY bei offener App gleich die Abfrage statt eines Hinweises: ein Tipp weniger.
      case NoticeMessage(notice: PlaceRequested(:final String itemId)):
        _askPlace(context, itemId);
      // WHY Abfrage statt Hinweis: ein Tipp entscheidet; Ablehnen geht auch später im Verlauf.
      case NoticeMessage(notice: final FriendItemWaiting n):
        _askAccept(context, s, n);
      case NoticeMessage(:final notice):
        final NoticeText t = s.notice(notice);
        say('${t.title} – ${t.body}');
      case ClipboardEmpty():
        // WHY: Linux/Windows lesen keine Bilder; „leer" wäre bei einem Bildschirmfoto falsch.
        say(
          hasImageClipboard(_controller.platform.kind) ? s.clipboardEmpty : s.clipboardEmptyOrImage,
        );
      case FilesSkipped(:final int count):
        say(s.filesSkipped(count));
      case PickedFilesUnreadable():
        say(s.pickedFilesUnreadable);
      case NotSetUp():
        say(s.notSetUp);
      case TooLarge(:final List<String> names, :final int maxBytes):
        say(s.tooLarge(names.join(', '), s.bytes(maxBytes)));
      case ZipTooLarge(:final int maxBytes):
        say(s.zipTooLarge(s.bytes(maxBytes)));
      case LinkNotSetUp():
        say(s.linkNotSetUp);
      case LinkFailed(:final LinkFailure reason, :final String? code):
        say(s.linkFailed(reason, code));
      case ConfirmLargeLink(:final String name, :final int size):
        unawaited(_confirmLargeLink(context, s, name, size));
      case LinkReady(:final LinkRecord record):
        unawaited(showLinkReady(context, _controller, record));
    }
  }

  Future<void> _confirmLargeLink(BuildContext context, Strings s, String name, int size) async {
    final bool? go = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(s.largeLinkTitle),
        content: Text(s.largeLinkBody(name, s.bytes(size))),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(s.cancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(s.upload)),
        ],
      ),
    );
    _controller.confirmLargeLink(go: go ?? false);
  }

  /// Höchstens eine Abfrage zugleich; weitere stehen im Verlauf (Annehmen/Ablehnen).
  void _askAccept(BuildContext context, Strings s, FriendItemWaiting n) {
    if (_acceptOpen) {
      return;
    }
    _acceptOpen = true;
    final ScaffoldMessengerState? messenger = _messenger.currentState;
    unawaited(
      _acceptDialog(context, s, n).then((bool? take) {
        _acceptOpen = false;
        // WHY null (Dialog weggewischt) = nichts: das Element wartet weiter im Verlauf.
        if (take == null || messenger == null || _controller.phase != AppPhase.ready) {
          return;
        }
        final AppNode node = _controller.node;
        unawaited(
          runShownBy(
            messenger,
            s,
            'AnnehmenDialog',
            () => take ? node.acceptItem(n.itemId) : node.declineItem(n.itemId),
          ),
        );
      }),
    );
  }

  Future<bool?> _acceptDialog(
    BuildContext context,
    Strings s,
    FriendItemWaiting n,
  ) => showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      content: Text(s.friendAsks(n.sender, n.kind, s.bytes(n.size))),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(s.declineItem)),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(s.acceptItem)),
      ],
    ),
  );

  /// Höchstens eine Abfrage zugleich (ein Stapel meldet sich je Element).
  void _askPlace(BuildContext context, String itemId) {
    if (_placeOpen) {
      return;
    }
    _placeOpen = true;
    unawaited(
      openPlaceSheet(context, _controller, itemId).whenComplete(() {
        _placeOpen = false;
      }),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _controller,
    builder: (BuildContext context, _) => _app(context),
  );

  /// Design nur aus den Einstellungen des laufenden Knotens; solange es keinen gibt, wie das System.
  ThemeMode get _themeMode => _controller.phase == AppPhase.ready
      ? themeModeOf(_controller.node.settings.theme)
      : ThemeMode.system;

  void _openSettings() {
    final BuildContext? context = _navigator.currentContext;
    if (context != null && _controller.phase == AppPhase.ready) {
      openSettings(context, _controller, fastCrypto: widget.fastCrypto);
    }
  }

  Widget _app(BuildContext context) => MaterialApp(
    title: 'SimpleShare',
    themeMode: _themeMode,
    builder: (BuildContext context, Widget? child) => UndoScope(
      queue: _undo,
      child: AppKeys(navigator: _navigator, onSettings: _openSettings, undo: _undo, child: child),
    ),
    navigatorKey: _navigator,
    scaffoldMessengerKey: _messenger,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: <Locale>[for (final String code in supportedLanguages) Locale(code)],
    // WHY ohne eigenen ListenableBuilder: `build` hört schon auf den Controller (Design, S3).
    home: Builder(
      builder: (BuildContext context) => switch (_controller.phase) {
        AppPhase.starting => const Scaffold(body: Center(child: CircularProgressIndicator())),
        AppPhase.setup => SetupScreen(controller: _controller),
        AppPhase.ready => HomeScreen(controller: _controller, fastCrypto: widget.fastCrypto),
        AppPhase.failed => FailedView(controller: _controller),
      },
    ),
  );
}

/// Start gescheitert (UX E2): Meldung mit Fehlernummer, „Neu laden" und das Protokoll zum Kopieren
/// – nie eine leere Seite.  WHY Kopieren hier: die Einstellungen sind ohne Start nicht erreichbar.
class FailedView extends StatelessWidget {
  const FailedView({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return Scaffold(
      body: PageBody(
        children: <Widget>[
          Text(s.startFailed(controller.failureCode ?? '')),
          const SizedBox(height: Gap.m),
          Wrap(
            spacing: Gap.s,
            runSpacing: Gap.s,
            children: <Widget>[
              FilledButton(
                onPressed: () => runShown(context, controller.reload),
                child: Text(s.reload),
              ),
              CopyErrorLogButton(controller: controller),
            ],
          ),
        ],
      ),
    );
  }
}
