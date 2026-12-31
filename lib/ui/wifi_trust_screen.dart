// WHAT: Vertraute WLANs (PLAN D27): aktuelles WLAN mit einem Tipp vertrauen, Namen von Hand eintragen, entfernen (mit Rückgängig), eigener Hotspot (Android).
// WHY: eigener Bildschirm: die Liste wächst; die Einstellungen bleiben eine ruhige Seite.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/app_platform.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/app/wifi_trust.dart';
import 'package:simpleshare/core/discovery/wifi.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/keys.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';
import 'package:simpleshare/ui/undo.dart';

class WifiTrustScreen extends StatelessWidget {
  const WifiTrustScreen({required this.controller, super.key});

  final AppController controller;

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
      void save(AppSettings next) => runShown(context, () => controller.updateSettings(next));
      return Scaffold(
        appBar: ScreenBar(title: Text(s.trustedWifis)),
        body: PageBody(
          children: <Widget>[
            Text(s.trustedWifisHint),
            const SizedBox(height: Gap.m),
            CurrentWifi(controller: controller),
            const SizedBox(height: Gap.m),
            for (final TrustedWifi wifi in settings.trustedWifis)
              if (!UndoScope.of(context).isPending(_removeKey(wifi)))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.wifi_lock),
                  title: Text(wifi.ssid),
                  subtitle: Text(switch (wifi.security) {
                    null => s.wifiAnyPassword,
                    WifiSecurity.enterprise => s.wifiLogin,
                    WifiSecurity.personal => s.wifiPassword,
                    // WHY: `TrustedWifi` lässt nur personal/enterprise zu (assert, fromJson).
                    WifiSecurity.open ||
                    WifiSecurity.owe ||
                    WifiSecurity.wep ||
                    WifiSecurity.unknown => throw StateError('Nicht vertraubar: ${wifi.security}'),
                  }),
                  trailing: IconButton(
                    key: ValueKey<String>('wifi-remove-${wifi.ssid}-${wifi.security?.name}'),
                    icon: const Icon(Icons.close),
                    tooltip: s.wifiRemove,
                    onPressed: () => _remove(context, wifi),
                  ),
                ),
            if (controller.platform.kind == DevicePlatform.android)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: const Icon(Icons.wifi_tethering),
                title: Text(s.wifiOwnHotspot),
                subtitle: Text(s.wifiOwnHotspotHint),
                value: settings.trustOwnHotspot,
                onChanged: (bool v) => save(settings.copyWith(trustOwnHotspot: v)),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey<String>('wifi-add-name'),
                icon: const Icon(Icons.edit_outlined),
                label: Text(s.wifiAddByName),
                onPressed: () => _addByName(context),
              ),
            ),
          ],
        ),
      );
    },
  );

  /// Entfernen ohne Rückfrage: sofort ausgeblendet, 5 s „Rückgängig", dann entfernt (UX D1).
  void _remove(BuildContext context, TrustedWifi wifi) => UndoScope.of(context).schedule(
    context,
    key: _removeKey(wifi),
    message: stringsOf(context).wifiRemoved(wifi.ssid),
    run: () => controller.updateSettings(
      controller.node.settings.copyWith(
        trustedWifis: withoutTrusted(controller.node.settings.trustedWifis, wifi),
      ),
    ),
  );

  Future<void> _addByName(BuildContext context) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => const WifiNameDialog(),
    );
    if (name == null || !context.mounted) {
      return;
    }
    runShown(
      context,
      () => controller.updateSettings(
        controller.node.settings.copyWith(
          trustedWifis: withTrustedName(controller.node.settings.trustedWifis, name),
        ),
      ),
    );
  }
}

String _removeKey(TrustedWifi wifi) => 'wifi:${wifi.ssid}:${wifi.security?.name}';

/// Aktuelles WLAN: Knopf „vertrauen" oder der Grund, warum es nicht geht (mit „Erlauben").
/// Auch in den Einstellungen unter der Auswahl gezeigt.
class CurrentWifi extends StatelessWidget {
  const CurrentWifi({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final AppSettings settings = controller.node.settings;
    final WifiStatus status = wifiStatus(
      currentWifi(controller.node.network),
      settings.trustedWifis,
    );
    Widget line(String text, {Widget? action}) => ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.wifi),
      title: Text(text),
      trailing: action,
    );
    return switch (status) {
      NoWifi() => line(s.wifiNone),
      WifiTrusted(:final KnownWifi wifi) => line(s.wifiIsTrusted(wifi.ssid)),
      WifiNotTrustable(:final KnownWifi wifi) => line(
        wifi.security == WifiSecurity.unknown
            ? s.wifiSecurityUnknown(wifi.ssid)
            : s.wifiNoPassword(wifi.ssid),
      ),
      WifiTrustable(:final KnownWifi wifi) => Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          key: const ValueKey<String>('wifi-trust-current'),
          icon: const Icon(Icons.wifi_lock),
          label: Text(s.trustCurrentWifi(wifi.ssid)),
          onPressed: () => runShown(
            context,
            () => controller.updateSettings(
              controller.node.settings.copyWith(
                trustedWifis: withTrusted(controller.node.settings.trustedWifis, wifi),
              ),
            ),
          ),
        ),
      ),
      WifiNameUnreadable(reason: WifiUnreadable.permission) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          line(
            s.wifiNeedsPermission,
            action: TextButton(
              key: const ValueKey<String>('wifi-allow'),
              onPressed: () => runShown(context, () => askWifiName(context, controller)),
              child: Text(s.wifiAllow),
            ),
          ),
          Text(s.wifiPermissionNote, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      WifiNameUnreadable(reason: WifiUnreadable.locationOff) => line(
        s.wifiLocationOff,
        action: TextButton(
          key: const ValueKey<String>('wifi-location-on'),
          onPressed: () => runShown(context, controller.platform.openLocationSettings),
          child: Text(s.wifiLocationOn),
        ),
      ),
      WifiNameUnreadable(reason: WifiUnreadable.unknown) => line(s.wifiUnreadable),
    };
  }
}

/// Fragt nach dem Recht für den WLAN-Namen; früher abgelehnt → Systemeinstellung der App.
/// WHY auch beim Wählen der Stufe: wer unterwegs einstellt, sähe den Hinweis sonst erst im WLAN.
Future<void> askWifiName(BuildContext context, AppController controller) async {
  final Strings s = stringsOf(context);
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  switch (await controller.platform.allowWifiName()) {
    case WifiPermission.granted:
      return;
    case WifiPermission.denied:
      messenger.showSnackBar(SnackBar(content: Text(s.wifiPermissionDenied)));
    case WifiPermission.blocked:
      await controller.platform.openPermissionSettings();
  }
}

/// Name eines WLANs von Hand.  Enter = Hinzufügen; ungültig → Hinweis am Feld, nichts gespeichert.
class WifiNameDialog extends StatefulWidget {
  const WifiNameDialog({super.key});

  @override
  State<WifiNameDialog> createState() => _WifiNameDialogState();
}

class _WifiNameDialogState extends State<WifiNameDialog> {
  final TextEditingController _name = TextEditingController();
  bool _invalid = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      Navigator.of(context).pop(typedWifiName(_name.text));
    } on FormatException {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    // WHY Taste zusätzlich zu onSubmitted: Enter erreicht das Feld am Desktop nicht immer (Fokus
    // auf einem Knopf); so löst Enter überall im Dialog „Hinzufügen" aus (UX K4).
    return FormKeys(
      submit: _submit,
      submitKey: AppKey.confirm,
      child: AlertDialog(
        title: Text(s.wifiAddByName),
        content: TextField(
          key: const ValueKey<String>('wifi-name-field'),
          controller: _name,
          autofocus: true,
          decoration: InputDecoration(
            labelText: s.wifiNameLabel,
            errorText: _invalid ? s.wifiNameInvalid : null,
          ),
          onSubmitted: (_) => _submit(),
        ),
        actions: <Widget>[
          keyTooltip(
            context,
            s.cancel,
            AppKey.leave,
            TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.cancel)),
          ),
          keyTooltip(
            context,
            s.wifiAdd,
            AppKey.confirm,
            FilledButton(
              key: const ValueKey<String>('wifi-name-add'),
              onPressed: _submit,
              child: Text(s.wifiAdd),
            ),
          ),
        ],
      ),
    );
  }
}
