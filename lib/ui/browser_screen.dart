// WHAT: „Mit Person in der Nähe teilen" (PLAN D42): ein großer QR-Code (Link), Link kopieren/teilen, klein darunter der Hotspot als zweiter Weg; Rückfrage, Fortschritt, Ergebnis.
// WHY: Bildschirm besitzt die Sitzung: der Port ist nur offen, solange er offen ist.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/browser_exchange.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/browser/announcement.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/qr_view.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';

/// Öffnet den Bildschirm für [create] (Empfangen oder Senden).
void openBrowserExchange(
  BuildContext context,
  AppController controller,
  Future<BrowserExchange?> Function() create,
) => runShown(context, () async {
  // `null` = nichts zu zeigen (Grund schon gemeldet).
  final BrowserExchange? exchange = await create();
  if (exchange == null) {
    return;
  }
  if (!context.mounted) {
    await exchange.stop();
    return;
  }
  await openScreen<void>(context, (_) => BrowserScreen(controller: controller, exchange: exchange));
});

class BrowserScreen extends StatefulWidget {
  const BrowserScreen({required this.controller, required this.exchange, super.key});

  final AppController controller;
  final BrowserExchange exchange;

  @override
  State<BrowserScreen> createState() => _BrowserScreenState();
}

class _BrowserScreenState extends State<BrowserScreen> {
  BrowserExchange get _x => widget.exchange;
  Timer? _close;

  @override
  void initState() {
    super.initState();
    _x.addListener(_closeAfterResult);
    unawaited(_x.start());
  }

  @override
  void dispose() {
    _close?.cancel();
    _x.removeListener(_closeAfterResult);
    unawaited(_x.stop());
    super.dispose();
  }

  /// Ergebnis ohne Text: kurz zeigen, dann schließen.  Mit Text bleibt er zum Kopieren offen.
  void _closeAfterResult() {
    if (_x.state case ExchangeFinished(:final ExchangeResult result)
        when _close == null && !(result is ExchangeReceived && result.text != null)) {
      _close = Timer(config.browserResultShown, () {
        if (mounted) {
          Navigator.of(context).maybePop();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return Scaffold(
      appBar: ScreenBar(
        title: Text(_x.mode is ReceiveMode ? s.browserReceive : s.browserSend),
        actions: <Widget>[
          IconButton(
            tooltip: s.browserInfoTitle,
            icon: const Icon(Icons.info_outline),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (BuildContext context) => AlertDialog(
                title: Text(s.browserInfoTitle),
                content: SingleChildScrollView(child: Text(s.browserInfo)),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(s.browserDone),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _x,
        builder: (BuildContext context, _) => PageBody(children: _content(context, s, _x.state)),
      ),
    );
  }

  List<Widget> _content(BuildContext context, Strings s, ExchangeState state) {
    final TextTheme text = Theme.of(context).textTheme;
    return switch (state) {
      ExchangeStarting() => <Widget>[
        const Center(child: CircularProgressIndicator()),
        const SizedBox(height: Gap.m),
        Center(child: Text(s.browserStarting)),
      ],
      ExchangeFailed(:final ExchangeFailure reason, :final String detail) => <Widget>[
        Text(s.browserFailure(reason)),
        const SizedBox(height: Gap.m),
        if (detail.isNotEmpty) ...<Widget>[
          // WHY auswählbar: Nutzer kann den Befund kopieren und melden.
          SelectableText(detail, style: text.bodySmall),
          const SizedBox(height: Gap.m),
        ],
        ..._failureActions(context, s, reason),
      ],
      ExchangeOpen() => _open(context, s, text, state),
      ExchangeFinished(:final ExchangeResult result) => <Widget>[
        ..._result(context, s, result),
        const SizedBox(height: Gap.l),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.browserDone)),
      ],
    };
  }

  List<Widget> _failureActions(BuildContext context, Strings s, ExchangeFailure reason) {
    final Widget done = FilledButton(
      onPressed: () => Navigator.of(context).pop(),
      child: Text(s.browserDone),
    );
    final Widget retry = FilledButton(
      onPressed: () => runShown(context, _x.retry),
      child: Text(s.browserRetry),
    );
    return switch (reason) {
      ExchangeFailure.saveFailed || ExchangeFailure.tooLarge => <Widget>[done],
      ExchangeFailure.wifiLost => <Widget>[
        FilledButton(
          onPressed: () => runShown(context, _x.useHotspot),
          child: Text(s.browserUseHotspot),
        ),
        const SizedBox(height: Gap.s),
        OutlinedButton(onPressed: () => runShown(context, _x.retry), child: Text(s.browserRetry)),
      ],
      ExchangeFailure.incompatibleMode => <Widget>[
        OutlinedButton(
          onPressed: () => runShown(context, widget.controller.platform.openWifiSettings),
          child: Text(s.browserOpenWifi),
        ),
        const SizedBox(height: Gap.s),
        retry,
      ],
      ExchangeFailure.unsupported ||
      ExchangeFailure.permissionDenied ||
      ExchangeFailure.noChannel ||
      ExchangeFailure.tetheringDisallowed ||
      ExchangeFailure.generic ||
      ExchangeFailure.noAddress ||
      ExchangeFailure.hotspotLost => <Widget>[retry],
    };
  }

  List<Widget> _open(BuildContext context, Strings s, TextTheme text, ExchangeOpen open) {
    final Announcement? asking = open.asking;
    final HotspotCredentials? hotspot = open.hotspot;
    final Widget linkButtons = Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton(
            onPressed: () => runShown(context, _x.copyLink),
            child: Text(s.browserCopyLink),
          ),
        ),
        if (widget.controller.canShareLinks) ...<Widget>[
          const SizedBox(width: Gap.s),
          Expanded(
            child: OutlinedButton(
              onPressed: () => runShown(context, _x.shareLink),
              child: Text(s.browserShareLink),
            ),
          ),
        ],
      ],
    );
    return <Widget>[
      if (asking != null) _Question(asking: asking, exchange: _x),
      if (open.total > 0) ...<Widget>[
        LinearProgressIndicator(value: open.bytes / open.total),
        const SizedBox(height: Gap.m),
      ],
      if (hotspot != null) ...<Widget>[
        Text(s.browserStep1, style: text.titleMedium),
        const SizedBox(height: Gap.s),
        Center(
          child: QrView(
            data: wifiQr(ssid: hotspot.ssid, passphrase: hotspot.passphrase),
          ),
        ),
        const SizedBox(height: Gap.s),
        SelectableText(s.browserWifi(hotspot.ssid, hotspot.passphrase)),
        Text(s.browserNoInternet, style: text.bodySmall),
        const SizedBox(height: Gap.l),
        Text(s.browserStep2, style: text.titleMedium),
        const SizedBox(height: Gap.s),
        Center(child: QrView(data: open.url.toString())),
      ] else ...<Widget>[
        Center(child: QrView(data: open.url.toString(), size: 280)),
        const SizedBox(height: Gap.s),
        Center(child: Text(s.browserScanWifi, textAlign: TextAlign.center)),
      ],
      const SizedBox(height: Gap.m),
      linkButtons,
      const SizedBox(height: Gap.m),
      if (asking == null && open.total == 0)
        Center(child: Text(s.browserWaiting, style: text.bodySmall)),
      if (hotspot == null) ...<Widget>[
        const SizedBox(height: Gap.l),
        Center(
          child: TextButton(
            onPressed: () => runShown(context, _x.useHotspot),
            child: Text(
              s.browserUseHotspot,
              style: text.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _result(BuildContext context, Strings s, ExchangeResult result) => switch (result) {
    ExchangeReceived(:final int fileCount, :final String? text, :final String? sender) => <Widget>[
      Text(s.browserReceived(fileCount, sender)),
      if (text != null) ...<Widget>[
        const SizedBox(height: Gap.m),
        Text(s.browserUnconfirmed, style: Theme.of(context).textTheme.bodySmall),
        SelectableText(text),
        const SizedBox(height: Gap.s),
        OutlinedButton(
          onPressed: () =>
              runShown(context, () => widget.controller.platform.setClipboardText(text)),
          child: Text(s.browserCopy),
        ),
      ],
    ],
    ExchangeDelivered() => <Widget>[Text(s.browserDelivered)],
    ExchangeDeclined() => <Widget>[Text(s.browserDeclined)],
    ExchangeIdle() => <Widget>[Text(s.browserIdle)],
  };
}

/// Rückfrage beim Empfänger: wer, wie viel; Annehmen/Ablehnen.
class _Question extends StatelessWidget {
  const _Question({required this.asking, required this.exchange});

  final Announcement asking;
  final BrowserExchange exchange;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(
              s.browserAsking(
                asking.sender,
                asking.files.length,
                asking.totalBytes,
                asking.text != null,
              ),
            ),
            Text(s.browserUnconfirmed, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: Gap.s),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton(
                  onPressed: () => exchange.answer(yes: false),
                  child: Text(s.browserDecline),
                ),
                const SizedBox(width: Gap.s),
                FilledButton(
                  onPressed: () => exchange.answer(yes: true),
                  child: Text(s.browserAccept),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
