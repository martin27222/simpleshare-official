// WHAT: Geräte der Gruppe und Freunde (PLAN D45): Prüfcode, Erreichbarkeit je Weg mit Prüfen-Knopf (PLAN D24), sperren (D3).  Antippen eines Wegs → Detailansicht mit Adressen (D23, `way_sheet.dart`).
// WHY: eigener Bildschirm: selten gebraucht, aber dann mit allen Angaben je Gerät.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/way_details.dart';
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/friends_section.dart';
import 'package:simpleshare/ui/home_screen.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';
import 'package:simpleshare/ui/undo.dart';
import 'package:simpleshare/ui/way_sheet.dart';

void openDevices(BuildContext context, AppController controller) =>
    openScreen<void>(context, (_) => DevicesScreen(controller: controller));

class DevicesScreen extends StatelessWidget {
  const DevicesScreen({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, _) {
      final Strings s = stringsOf(context);
      final AppView? view = controller.view;
      return Scaffold(
        appBar: ScreenBar(
          title: Text(s.devices),
          actions: <Widget>[
            BusyButton(
              icon: Icons.refresh,
              work: controller.checkAll,
              builder: (BuildContext context, Widget icon, VoidCallback? onPressed) =>
                  IconButton(tooltip: s.checkAll, icon: icon, onPressed: onPressed),
            ),
          ],
        ),
        body: view == null
            ? const Center(child: CircularProgressIndicator())
            : PageBody(children: _content(context, s, view)),
      );
    },
  );

  List<Widget> _content(BuildContext context, Strings s, AppView view) {
    final AppNode node = controller.node;
    final String self = node.identity.deviceId;
    final List<DeviceRecord> pending = (view.devices?.pending ?? const <DeviceRecord>[])
        .where((DeviceRecord d) => !blockPending(context, d.id))
        .toList();
    final List<TrustedDevice> others =
        view.trust.devices.values
            .where((TrustedDevice d) => d.id != self && !blockPending(context, d.id))
            .toList()
          ..sort((TrustedDevice a, TrustedDevice b) => a.name.compareTo(b.name));
    return <Widget>[
      if (pending.isNotEmpty) SectionTitle(s.pendingDevices),
      for (final DeviceRecord device in pending)
        PendingDeviceCard(controller: controller, device: device),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.smartphone),
        title: Text('${node.identity.name} (${s.thisDevice})'),
        subtitle: Text(
          '${s.checkCodeLabel}: ${verificationCode(node.identity.keyPair.publicKey)}\n'
          '${s.receivePort(node.receivePort)}\n'
          '${ownAddressLine(s, controller)}',
        ),
        isThreeLine: true,
      ),
      if (others.isEmpty) Text(s.noOtherDevices),
      for (final TrustedDevice device in others) _deviceCard(context, s, device),
      ...friendsSection(context, controller, view.friends),
    ];
  }

  Widget _deviceCard(BuildContext context, Strings s, TrustedDevice device) => Card(
    child: Padding(
      padding: const EdgeInsets.all(Gap.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(device.name, style: Theme.of(context).textTheme.titleMedium),
          Text(
            '${s.platformName(device.platform)} · ${s.checkCodeLabel}: '
            '${verificationCode(device.publicKey)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: Gap.s),
          for (final Way way in Way.values) _wayRow(context, s, device, way),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => blockDevice(context, controller, device.id, device.name),
              child: Text(s.block, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            ),
          ),
        ],
      ),
    ),
  );

  /// Eine Zeile je Weg: Status, Knopf „Prüfen" (abschaltbar), Antippen öffnet die Details.
  Widget _wayRow(BuildContext context, Strings s, TrustedDevice device, Way way) => InkWell(
    onTap: () => openWaySheet(context, controller, device, way),
    child: Row(
      children: <Widget>[
        // WHY Expanded statt Flexible + Spacer: Spacer bekam die halbe Breite, der Status wurde zur Spalte.
        Expanded(
          child: WayStatus(
            way: wayName(s, way),
            check: lastCheckOf(controller, device.id, way),
            detail: currentIp(controller, device.id, way),
          ),
        ),
        if (controller.node.settings.showCheckButtons)
          BusyButton(
            icon: Icons.refresh,
            work: () => controller.checkWay(device.id, way),
            builder: (BuildContext context, Widget icon, VoidCallback? onPressed) => IconButton(
              tooltip: s.checkWay,
              iconSize: Gap.l,
              visualDensity: VisualDensity.compact,
              icon: icon,
              onPressed: onPressed,
            ),
          ),
        const Icon(Icons.chevron_right),
      ],
    ),
  );
}

String _blockKey(String deviceId) => 'block:$deviceId';

/// Wartet die Sperre von [deviceId] noch auf Ablauf der Rückgängig-Frist?  Dann ausblenden.
bool blockPending(BuildContext context, String deviceId) =>
    UndoScope.of(context).isPending(_blockKey(deviceId));

/// Gerät sperren: sofort ausgeblendet, 5 s Rückgängig, dann gesperrt (UX D1).
void blockDevice(BuildContext context, AppController controller, String deviceId, String name) =>
    UndoScope.of(context).schedule(
      context,
      key: _blockKey(deviceId),
      message: stringsOf(context).deviceBlocked(name),
      run: () => controller.blockDevice(deviceId),
    );
