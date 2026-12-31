// WHAT: Startbildschirm: senden, abrufen, wartende Geräte zulassen, Aktivität (Fortschritt), Verlauf.
// WHY: alles auf einer Seite: der häufigste Weg (senden, nachsehen ob angekommen) braucht so keinen Wechsel des Bildschirms.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/activity_list.dart';
import 'package:simpleshare/ui/browser_screen.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/devices_screen.dart';
import 'package:simpleshare/ui/keys.dart';
import 'package:simpleshare/ui/links_screen.dart';
import 'package:simpleshare/ui/server_move_screen.dart';
import 'package:simpleshare/ui/settings_screen.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';

/// Große Senden-Knöpfe (am Handy seltener daneben getippt); Breite über `ButtonRow` (UX M1).
final ButtonStyle _sendStyle = FilledButton.styleFrom(minimumSize: const Size(0, sendButtonHeight));

class HomeScreen extends StatelessWidget {
  const HomeScreen({required this.controller, required this.fastCrypto, super.key});

  final AppController controller;
  final bool fastCrypto;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final AppView? view = controller.view;
    return Scaffold(
      appBar: ScreenBar(
        title: Text(s.appName),
        actions: <Widget>[
          if (controller.canUseBrowser)
            IconButton(
              tooltip: s.browserReceive,
              icon: const Icon(Icons.wifi_tethering),
              onPressed: () => openBrowserExchange(context, controller, controller.browserReceive),
            ),
          if (controller.hasServer)
            IconButton(
              tooltip: s.myLinks,
              icon: const Icon(Icons.link),
              onPressed: () => openLinks(context, controller),
            ),
          IconButton(
            tooltip: s.devices,
            icon: const Icon(Icons.devices),
            onPressed: () => openDevices(context, controller),
          ),
          IconButton(
            tooltip: withKey(s.settings, AppKey.settings, Theme.of(context).platform),
            icon: const Icon(Icons.settings),
            onPressed: () => openSettings(context, controller, fastCrypto: fastCrypto),
          ),
        ],
      ),
      body: view == null
          ? const Center(child: CircularProgressIndicator())
          : PageBody(children: _content(context, s, view)),
    );
  }

  List<Widget> _content(BuildContext context, Strings s, AppView view) {
    final AppNode node = controller.node;
    final AppSettings settings = node.settings;
    String nameOf(String id, String? friendId) => view.nameOf(id, friendId) ?? s.unknownDevice;
    // Zugeklappt: nur, was seit dem Öffnen der App fertig wurde (bleibt bis zum Verlassen stehen).
    final DateTime? openSince = controller.openSince;
    final List<HistoryEntry> history = settings.showHistory
        ? view.history
        : view.history
              .where((HistoryEntry e) => openSince != null && !e.at.isBefore(openSince))
              .toList();
    return <Widget>[
      if (view.devices?.selfApproved == false)
        _Banner(
          title: s.waitingForApproval,
          code: verificationCode(node.identity.keyPair.publicKey),
        ),
      if (view.devices?.moved case final ServerMoveNotice moved)
        _MovedCard(controller: controller, url: moved.url),
      for (final DeviceRecord device in view.devices?.pending ?? const <DeviceRecord>[])
        if (!blockPending(context, device.id))
          PendingDeviceCard(controller: controller, device: device),
      ButtonRow(
        children: <Widget>[
          FilledButton.icon(
            style: _sendStyle,
            onPressed: () => runShown(context, controller.pickAndSend),
            icon: const Icon(Icons.upload_file),
            label: Text(s.sendFile),
          ),
        ],
      ),
      // WHY ohne Konto weg: keine eigenen Geräte für die Zwischenablage, kein Server zum Abrufen (E3).
      if (controller.hasServer) ...<Widget>[
        const SizedBox(height: Gap.s),
        ButtonRow(
          children: <Widget>[
            FilledButton.tonalIcon(
              style: _sendStyle,
              onPressed: () => runShown(context, () => controller.sendClipboard(viaSystem: false)),
              icon: const Icon(Icons.content_paste_go),
              label: Text(s.sendClipboard),
            ),
          ],
        ),
        const SizedBox(height: Gap.s),
        BusyButton(
          icon: Icons.sync,
          work: controller.syncNow,
          builder: (BuildContext context, Widget icon, VoidCallback? onPressed) =>
              OutlinedButton.icon(onPressed: onPressed, icon: icon, label: Text(s.syncNow)),
        ),
        const SizedBox(height: Gap.s),
        Text(switch (node.lastSync) {
          null => s.noSyncYet,
          final last => s.lastSync(formatTime(last.at), last.report.stop),
        }, style: Theme.of(context).textTheme.bodySmall),
      ],
      ActivityRows(controller: controller, view: view),
      _HistoryHeader(
        title: s.history,
        open: settings.showHistory,
        onTap: () => runShown(
          context,
          () => controller.updateSettings(settings.copyWith(showHistory: !settings.showHistory)),
        ),
      ),
      if (settings.showHistory && history.isEmpty) Text(s.nothingYet),
      for (final HistoryEntry entry in history)
        HistoryTile(
          entry: entry,
          nameOf: nameOf,
          details: settings.showTransferDetails,
          stages: settings.showStageTimes,
        ),
    ];
  }
}

/// „Verlauf" mit Pfeil; Tipp klappt auf/zu (dieselbe Einstellung wie in den Einstellungen).
class _HistoryHeader extends StatelessWidget {
  const _HistoryHeader({required this.title, required this.open, required this.onTap});

  final String title;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.s),
    child: InkWell(
      onTap: onTap,
      child: Row(
        children: <Widget>[
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(width: Gap.s),
          Icon(open ? Icons.expand_less : Icons.expand_more),
        ],
      ),
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner({required this.title, required this.code});

  final String title;
  final String code;

  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.tertiaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(Gap.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(title),
          const SizedBox(height: Gap.s),
          SelectableText(code, style: codeStyle(context)),
        ],
      ),
    ),
  );
}

/// Hinweis „Gruppe ist umgezogen" mit Knopf zum Wechseln (PLAN D41).
class _MovedCard extends StatelessWidget {
  const _MovedCard({required this.controller, required this.url});

  final AppController controller;
  final Uri url;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return Card(
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(s.movedBanner(url.host)),
            const SizedBox(height: Gap.s),
            FilledButton(
              onPressed: () => openScreen<void>(
                context,
                (_) => ServerMoveScreen(controller: controller, announced: url),
              ),
              child: Text(s.followTitle),
            ),
          ],
        ),
      ),
    );
  }
}

/// Neues Gerät mit Prüfcode und „Zulassen" / „Sperren" (PLAN D3).
class PendingDeviceCard extends StatelessWidget {
  const PendingDeviceCard({required this.controller, required this.device, super.key});

  final AppController controller;
  final DeviceRecord device;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(s.newDevice, style: Theme.of(context).textTheme.titleSmall),
            Text('${device.name} · ${s.platformName(device.platform)}'),
            const SizedBox(height: Gap.s),
            Text(s.checkCodeLabel, style: Theme.of(context).textTheme.bodySmall),
            SelectableText(verificationCode(device.publicKey), style: codeStyle(context)),
            const SizedBox(height: Gap.s),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: <Widget>[
                TextButton(
                  onPressed: () => blockDevice(context, controller, device.id, device.name),
                  child: Text(s.block),
                ),
                const SizedBox(width: Gap.s),
                FilledButton(
                  onPressed: () => runShown(context, () => controller.approveDevice(device)),
                  child: Text(s.approve),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
