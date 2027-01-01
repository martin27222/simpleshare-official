// WHAT: Einstellungen dieses Geräts (PLAN D6, D9–D12, D26, D27, D31, PLAN_PUBLIC_LINKS L11).
// WHY: jeder Schalter speichert sofort: es gibt keinen Zwischenstand, den man verwerfen müsste.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/wifi_trust.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/sync/scheduler.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/link_settings.dart';
import 'package:simpleshare/ui/server_move_screen.dart';
import 'package:simpleshare/ui/settings_info.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';
import 'package:simpleshare/ui/wifi_trust_screen.dart';

/// Offene Einstellungsseiten; zählt über den Lebenszyklus der Seite.
/// WHY nicht über das Ende von `push`: wird der Navigator abgebaut (Test, Neustart), endet es nie.
int _settingsOpen = 0;

/// Öffnet die Einstellungen; sind sie schon offen (Cmd/Ctrl+, zweimal), passiert nichts.
void openSettings(BuildContext context, AppController controller, {required bool fastCrypto}) {
  if (_settingsOpen > 0) {
    return;
  }
  openScreen<void>(
    context,
    (_) => _CountOpen(
      child: SettingsScreen(controller: controller, fastCrypto: fastCrypto),
    ),
  );
}

class _CountOpen extends StatefulWidget {
  const _CountOpen({required this.child});

  final Widget child;

  @override
  State<_CountOpen> createState() => _CountOpenState();
}

class _CountOpenState extends State<_CountOpen> {
  @override
  void initState() {
    super.initState();
    _settingsOpen++;
  }

  @override
  void dispose() {
    _settingsOpen--;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({required this.controller, required this.fastCrypto, super.key});

  final AppController controller;
  final bool fastCrypto;

  /// „In vertrauten WLANs" gewählt → gleich die Liste mit „Aktuelles WLAN vertrauen" (PLAN D27).
  void _chooseWifiBackground(BuildContext context, WifiBackground? mode) {
    if (mode == null) {
      return;
    }
    runShown(context, () async {
      await controller.updateSettings(controller.node.settings.copyWith(backgroundWifi: mode));
      if (mode == WifiBackground.trusted && context.mounted) {
        _openWifiTrust(context);
        await askWifiName(context, controller);
      }
    });
  }

  void _openWifiTrust(BuildContext context) =>
      openScreen<void>(context, (_) => WifiTrustScreen(controller: controller));

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, _) {
      // WHY: beim Server-Wechsel (PLAN D41) startet der Knoten neu; solange gibt es keinen.
      if (controller.phase != AppPhase.ready) {
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      }
      final Strings s = stringsOf(context);
      final AppSettings settings = controller.node.settings;
      final bool hasServer = controller.hasServer;
      void save(AppSettings next) => runShown(context, () => controller.updateSettings(next));
      final AppSettings defaults = AppSettings.defaults(controller.platform.kind);
      // Weicht ein gefalteter Wert vom Standard ab?  Dann ist der Abschnitt offen (UX F4).
      bool differs(Object? Function(AppSettings) values) => values(settings) != values(defaults);
      Widget toggle(String title, bool value, AppSettings Function(bool) apply, {String? hint}) =>
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(title),
            subtitle: hint == null ? null : Text(hint),
            value: value,
            onChanged: (bool v) => save(apply(v)),
          );
      // Auswahl einer Frist in Sekunden (Zwischenablage, Dateien/gezielt).
      Widget ttlTile(
        String title,
        String hint,
        int value,
        List<int> choices,
        AppSettings Function(int) apply,
      ) => ChoiceTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: Text(hint),
        trailing: DropdownButton<int>(
          value: value,
          items: <DropdownMenuItem<int>>[
            for (final int n in choices)
              DropdownMenuItem<int>(value: n, child: Text(s.shortDuration(n))),
          ],
          onChanged: (int? v) => v == null ? null : save(apply(v)),
        ),
      );
      return Scaffold(
        appBar: ScreenBar(title: Text(s.settings)),
        body: PageBody(
          children: <Widget>[
            toggle(
              s.setDirectReceive,
              settings.directReceive,
              (bool v) => settings.copyWith(directReceive: v),
              hint: s.setDirectReceiveHint,
            ),
            if (hasServer) ...<Widget>[
              toggle(
                s.setBackgroundTailnet,
                settings.backgroundTailnet,
                (bool v) => settings.copyWith(backgroundTailnet: v),
                hint: s.setBackgroundTailnetHint,
              ),
            ],
            ChoiceTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.setBackgroundWifi),
              subtitle: Text(s.setBackgroundWifiHint),
              trailing: DropdownButton<WifiBackground>(
                key: const ValueKey<String>('wifi-background'),
                value: settings.backgroundWifi,
                items: <DropdownMenuItem<WifiBackground>>[
                  for (final WifiBackground mode in WifiBackground.values)
                    DropdownMenuItem<WifiBackground>(
                      value: mode,
                      child: Text(switch (mode) {
                        WifiBackground.never => s.setBackgroundWifiNever,
                        WifiBackground.trusted => s.setBackgroundWifiTrusted,
                        WifiBackground.always => s.setBackgroundWifiAlways,
                      }),
                    ),
                ],
                onChanged: (WifiBackground? mode) => _chooseWifiBackground(context, mode),
              ),
            ),
            if (settings.backgroundWifi == WifiBackground.trusted) ...<Widget>[
              ListTile(
                key: const ValueKey<String>('wifi-trusted-list'),
                contentPadding: const EdgeInsets.only(left: Gap.m),
                title: Text(s.trustedWifis),
                subtitle: settings.trustedWifis.isEmpty
                    ? null
                    : Text(settings.trustedWifis.map((TrustedWifi w) => w.ssid).join(', ')),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _openWifiTrust(context),
              ),
              Padding(
                padding: const EdgeInsets.only(left: Gap.m),
                child: CurrentWifi(controller: controller),
              ),
            ],
            ChoiceTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.setBackgroundGrace),
              subtitle: Text(s.setBackgroundGraceHint),
              trailing: DropdownButton<int>(
                value: settings.backgroundGraceSeconds,
                items: <DropdownMenuItem<int>>[
                  for (final int n in config.backgroundGraceChoices)
                    DropdownMenuItem<int>(
                      value: n,
                      child: Text(n == 0 ? s.off : s.shortDuration(n)),
                    ),
                ],
                onChanged: (int? v) => save(settings.copyWith(backgroundGraceSeconds: v)),
              ),
            ),
            if (hasServer)
              ChoiceTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.setPoll),
                trailing: DropdownButton<int?>(
                  value: settings.pollMinutes,
                  items: <DropdownMenuItem<int?>>[
                    DropdownMenuItem<int?>(child: Text(s.off)),
                    for (final int n in pollMinuteChoices(controller.platform.kind))
                      DropdownMenuItem<int?>(value: n, child: Text(s.minutes(n))),
                  ],
                  onChanged: (int? v) => save(settings.copyWith(pollMinutes: () => v)),
                ),
              ),
            FoldSection(
              key: const ValueKey<String>('fold-sizes'),
              label: s.foldSizes,
              hasValue: differs(
                (AppSettings a) =>
                    (a.largeAskBytes, a.directMaxBytes, a.webdavMaxBytes, a.browserSendMaxBytes),
              ),
              children: <Widget>[
                ChoiceTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.setLargeAsk),
                  subtitle: Text(s.setLargeAskHint),
                  trailing: DropdownButton<int>(
                    value: settings.largeAskBytes,
                    items: <DropdownMenuItem<int>>[
                      for (final int b in config.largeAskBytesChoices)
                        DropdownMenuItem<int>(value: b, child: Text(s.bytes(b))),
                    ],
                    onChanged: (int? b) =>
                        b == null ? null : save(settings.copyWith(largeAskBytes: b)),
                  ),
                ),
                ChoiceTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(s.setDirectMax),
                  subtitle: Text(s.setDirectMaxHint),
                  trailing: DropdownButton<int>(
                    value: settings.directMaxBytes,
                    items: <DropdownMenuItem<int>>[
                      for (final int b in config.directMaxBytesChoices)
                        DropdownMenuItem<int>(value: b, child: Text(s.bytes(b))),
                    ],
                    onChanged: (int? b) =>
                        b == null ? null : save(settings.copyWith(directMaxBytes: b)),
                  ),
                ),
                if (hasServer)
                  ChoiceTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.setWebdavMax),
                    subtitle: Text(s.setWebdavMaxHint),
                    trailing: DropdownButton<int>(
                      value: settings.webdavMaxBytes,
                      items: <DropdownMenuItem<int>>[
                        for (final int b in config.webdavMaxBytesChoices)
                          DropdownMenuItem<int>(value: b, child: Text(s.bytes(b))),
                      ],
                      onChanged: (int? b) =>
                          b == null ? null : save(settings.copyWith(webdavMaxBytes: b)),
                    ),
                  ),
                if (controller.canUseBrowser)
                  ChoiceTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(s.setBrowserMax),
                    subtitle: Text(s.setBrowserMaxHint),
                    trailing: DropdownButton<int>(
                      value: settings.browserSendMaxBytes,
                      items: <DropdownMenuItem<int>>[
                        for (final int b in config.browserSendMaxBytesChoices)
                          DropdownMenuItem<int>(value: b, child: Text(s.bytes(b))),
                      ],
                      onChanged: (int? b) =>
                          b == null ? null : save(settings.copyWith(browserSendMaxBytes: b)),
                    ),
                  ),
              ],
            ),
            toggle(
              s.setCopyText,
              settings.copyTextAutomatically,
              (bool v) => settings.copyWith(copyTextAutomatically: v),
            ),
            // WHY Visibility statt `if`: hält `build` unter der Komplexitätsgrenze.
            Visibility(
              visible: hasImageClipboard(controller.platform.kind),
              child: toggle(
                s.setOfferImageCopy,
                settings.offerImageCopy,
                (bool v) => settings.copyWith(offerImageCopy: v),
              ),
            ),
            FoldSection(
              key: const ValueKey<String>('fold-deadlines'),
              label: s.foldDeadlines,
              hasValue: differs(
                (AppSettings a) => (a.clipboardTtlSeconds, a.sendTtlSeconds, a.uploadWaitSeconds),
              ),
              children: <Widget>[
                ttlTile(
                  s.setClipboardTtl,
                  s.setClipboardTtlHint,
                  settings.clipboardTtlSeconds,
                  config.clipboardTtlChoices,
                  (int v) => settings.copyWith(clipboardTtlSeconds: v),
                ),
                ttlTile(
                  s.setSendTtl,
                  s.setSendTtlHint,
                  settings.sendTtlSeconds,
                  config.sendTtlChoices,
                  (int v) => settings.copyWith(sendTtlSeconds: v),
                ),
                ttlTile(
                  s.setUploadWait,
                  s.setUploadWaitHint,
                  settings.uploadWaitSeconds,
                  config.uploadWaitChoices,
                  (int v) => settings.copyWith(uploadWaitSeconds: v),
                ),
              ],
            ),
            toggle(
              s.setTextAsks,
              settings.textAsksRecipient,
              (bool v) => settings.copyWith(textAsksRecipient: v),
            ),
            _placeTile(
              context,
              s,
              s.setMediaPlace,
              settings.mediaPlace,
              mediaPlaces(controller.platform.kind),
              true,
            ),
            _placeTile(context, s, s.setFilePlace, settings.filePlace, filePlaces, false),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.setFolder),
              subtitle: Text(switch (settings.targetFolder) {
                null => s.noFolder,
                final String folder => folderLabel(folder),
              }),
              trailing: const Icon(Icons.folder_open),
              onTap: () => runShown(context, controller.chooseTargetFolder),
            ),
            ChoiceTile(
              contentPadding: EdgeInsets.zero,
              title: Text(s.setTheme),
              trailing: DropdownButton<ThemeChoice>(
                value: settings.theme,
                items: <DropdownMenuItem<ThemeChoice>>[
                  for (final ThemeChoice choice in ThemeChoice.values)
                    DropdownMenuItem<ThemeChoice>(value: choice, child: Text(s.themeName(choice))),
                ],
                onChanged: (ThemeChoice? v) => v == null ? null : save(settings.copyWith(theme: v)),
              ),
            ),
            toggle(
              s.setShowHistory,
              settings.showHistory,
              (bool v) => settings.copyWith(showHistory: v),
            ),
            toggle(
              s.setTransferDetails,
              settings.showTransferDetails,
              (bool v) => settings.copyWith(showTransferDetails: v),
            ),
            toggle(
              s.setStageTimes,
              settings.showStageTimes,
              (bool v) => settings.copyWith(showStageTimes: v),
            ),
            if (hasServer) ...<Widget>[
              SectionTitle(s.serverSection),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(s.moveServer),
                subtitle: Text(s.serverCurrent(controller.node.identity.account.baseUrl.host)),
                trailing: const Icon(Icons.drive_file_move_outline),
                onTap: () =>
                    openScreen<void>(context, (_) => ServerMoveScreen(controller: controller)),
              ),
              LinkSettingsSection(controller: controller),
            ],
            SettingsInfo(controller: controller, fastCrypto: fastCrypto),
          ],
        ),
      );
    },
  );

  Widget _placeTile(
    BuildContext context,
    Strings s,
    String title,
    SavePlace value,
    List<SavePlace> choices,
    bool media,
  ) => ChoiceTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    trailing: DropdownButton<SavePlace>(
      value: value,
      items: <DropdownMenuItem<SavePlace>>[
        for (final SavePlace place in choices)
          DropdownMenuItem<SavePlace>(value: place, child: Text(s.placeName(place))),
      ],
      onChanged: (SavePlace? place) => place == null
          ? null
          : runShown(context, () => controller.setSavePlace(place, media: media)),
    ),
  );
}
