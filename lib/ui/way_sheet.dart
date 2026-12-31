// WHAT: Detailansicht eines Wegs (WLAN, Tailnet, WebDAV) zu einem Gerät: Status, aktuelle und gemerkte Adressen mit Zeitpunkten, eigene Adressen, Eingabe einer Adresse oder eines Bereichs `a.b.c.*`.
// WHY: eigene Datei: die Geräteliste bleibt kurz; hier stehen die ausführlichen Angaben (PLAN D23, D24).

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/way_details.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/theme.dart';

/// Name eines Wegs in der Oberfläche.
String wayName(Strings s, Way way) => switch (way) {
  Way.lan => s.wifi,
  Way.tailnet => s.tailnet,
  Way.webdav => s.webdav,
};

/// Stand eines direkten Wegs zu [deviceId], gelesen aus EINER Quelle für Liste und Detailansicht.
DirectWayDetails directDetails(AppController controller, String deviceId, AddressKind kind) {
  final AppNode node = controller.node;
  return directWayDetails(
    kind: kind,
    addresses: controller.view!.addresses.of(deviceId),
    checks: node.reachability.checks(deviceId),
    isFresh: (DirectRoute route) => node.reachability.isFresh(deviceId, route),
    policy: controller.policy,
  );
}

/// Eigene Adressen dieses Geräts einer Art (die, an denen der Port offen ist bzw. wäre).
List<String> ownIps(AppController controller, AddressKind kind) => controller.node.ownAddresses
    .where((InternetAddress a) => controller.policy.kindOf(a) == kind)
    .map((InternetAddress a) => a.address)
    .toList();

/// „WLAN: 192.168.1.5 · Tailnet: keine" – eigene Adressen auf einen Blick.
String ownAddressLine(Strings s, AppController controller) {
  String join(List<String> ips) => ips.isEmpty ? s.noAddress : ips.join(', ');
  return '${s.wifi}: ${join(ownIps(controller, AddressKind.lan))} · '
      '${s.tailnet}: ${join(ownIps(controller, AddressKind.tailnet))}';
}

/// Adresse, über die das Gerät auf diesem Weg gerade erreichbar ist; `null` = keine / WebDAV.
String? currentIp(AppController controller, String deviceId, Way way) => switch (way.kind) {
  null => null,
  final AddressKind kind => directDetails(controller, deviceId, kind).current?.route.ip,
};

/// Letzte Prüfung eines Wegs: Ergebnis und Zeitpunkt; `null` = nie geprüft.
({bool ok, DateTime at})? lastCheckOf(AppController controller, String deviceId, Way way) =>
    switch (way.kind) {
      null => switch (controller.node.lastSync) {
        null => null,
        final last => (ok: last.report.stop == SyncStop.done, at: last.at),
      },
      final AddressKind kind => switch (directDetails(controller, deviceId, kind).status) {
        null => null,
        final check => (ok: check.ok, at: check.checkedAt),
      },
    };

Future<void> openWaySheet(
  BuildContext context,
  AppController controller,
  TrustedDevice device,
  Way way,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  builder: (BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, _) =>
        WaySheet(controller: controller, device: device, way: way),
  ),
);

/// Symbol + „WLAN: erreichbar (19:40)".
class WayStatus extends StatelessWidget {
  const WayStatus({required this.way, required this.check, this.detail, super.key});

  final String way;
  final ({bool ok, DateTime at})? check;

  /// Dezente Zusatzangabe dahinter (z. B. aktuelle Adresse); `null` = keine.
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final bool? ok = check?.ok;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(
          switch (ok) {
            null => Icons.help_outline,
            true => Icons.check_circle,
            false => Icons.cancel,
          },
          size: Gap.m,
          color: switch (ok) {
            null => Theme.of(context).disabledColor,
            true => AppColors.ok,
            false => AppColors.bad,
          },
        ),
        const SizedBox(width: Gap.s),
        // WHY ein Text.rich: die Adresse bricht bei wenig Platz mit um, statt den Status zu quetschen.
        Flexible(
          child: Text.rich(
            TextSpan(
              text: stringsOf(context).statusLine(
                way,
                ok: ok,
                time: switch (check) {
                  null => null,
                  final c => formatTime(c.at),
                },
              ),
              children: <InlineSpan>[
                if (detail case final String detail)
                  TextSpan(
                    text: '  $detail',
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: Theme.of(context).hintColor),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class WaySheet extends StatefulWidget {
  const WaySheet({required this.controller, required this.device, required this.way, super.key});

  final AppController controller;
  final TrustedDevice device;
  final Way way;

  @override
  State<WaySheet> createState() => _WaySheetState();
}

class _WaySheetState extends State<WaySheet> {
  final TextEditingController _input = TextEditingController();

  /// Rückmeldung zur letzten Eingabe, direkt unter dem Feld (eine Leiste läge hinter dem Blatt).
  String? _feedback;

  AppController get _controller => widget.controller;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final TextTheme text = Theme.of(context).textTheme;
    final String name = wayName(s, widget.way);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(Gap.m),
          children: <Widget>[
            Text(s.wayTitle(name, widget.device.name), style: text.titleMedium),
            const SizedBox(height: Gap.s),
            Row(
              children: <Widget>[
                Expanded(
                  child: WayStatus(
                    way: name,
                    check: lastCheckOf(_controller, widget.device.id, widget.way),
                  ),
                ),
                BusyButton(
                  icon: Icons.refresh,
                  work: () => _controller.checkWay(widget.device.id, widget.way),
                  builder: (BuildContext context, Widget icon, VoidCallback? onPressed) =>
                      IconButton(tooltip: s.checkWay, icon: icon, onPressed: onPressed),
                ),
              ],
            ),
            ...switch (widget.way.kind) {
              null => _webdav(s),
              final AddressKind kind => _direct(context, s, kind),
            },
          ],
        ),
      ),
    );
  }

  List<Widget> _webdav(Strings s) {
    final DateTime? presenceAt = _controller.view!.addresses.of(widget.device.id).presenceAt;
    return <Widget>[
      Text(switch (_controller.node.lastSync) {
        null => s.noSyncYet,
        final last => s.lastSync(formatTime(last.at), last.report.stop),
      }),
      Text(s.webdavShared),
      const SizedBox(height: Gap.s),
      Text(s.presenceLine(presenceAt == null ? null : formatTime(presenceAt))),
    ];
  }

  List<Widget> _direct(BuildContext context, Strings s, AddressKind kind) {
    final DirectWayDetails details = directDetails(_controller, widget.device.id, kind);
    final List<String> own = ownIps(_controller, kind);
    return <Widget>[
      SectionTitle(s.currentAddress),
      Text(switch (details.current) {
        null => s.noAddress,
        final current => '${current.route.ip}:${current.route.port}',
      }),
      SectionTitle(s.knownAddresses),
      if (details.rows.isEmpty) Text(s.noAddress),
      for (final AddressRow row in details.rows) _row(context, s, row),
      SectionTitle(s.ownAddresses),
      Text(own.isEmpty ? s.noAddress : own.join(', ')),
      SectionTitle(s.addAddress),
      Row(
        children: <Widget>[
          Expanded(
            child: TextField(
              controller: _input,
              keyboardType: TextInputType.text,
              decoration: InputDecoration(
                hintText: switch (kind) {
                  AddressKind.lan => s.addressHintLan,
                  AddressKind.tailnet => s.addressHintTailnet,
                },
              ),
            ),
          ),
          BusyButton(
            icon: Icons.search,
            work: () => _enter(s, kind),
            builder: (BuildContext context, Widget icon, VoidCallback? onPressed) =>
                IconButton(tooltip: s.ok, icon: icon, onPressed: onPressed),
          ),
        ],
      ),
      if (_feedback case final String feedback) Text(feedback),
    ];
  }

  Widget _row(BuildContext context, Strings s, AddressRow row) {
    String? time(DateTime? at) => at == null ? null : formatTime(at);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      title: Text(row.fixed ? '${row.ip} · ${s.fixedTag}' : row.ip),
      subtitle: Text(
        '${s.confirmedLine(time(row.confirmedAt))}\n'
        '${s.checkLine(ok: row.lastCheck?.ok, time: time(row.lastCheck?.checkedAt))}',
      ),
      isThreeLine: true,
      trailing: row.fixed
          ? IconButton(
              tooltip: s.cancel,
              icon: const Icon(Icons.delete_outline),
              onPressed: () => runShown(context, () => _removeFixed(row.ip)),
            )
          : null,
    );
  }

  Future<void> _removeFixed(String ip) => _controller.setFixedAddresses(
    widget.device.id,
    _controller.view!.addresses
        .of(widget.device.id)
        .fixed
        .where((String other) => other != ip)
        .toList(),
  );

  Future<void> _enter(Strings s, AddressKind kind) async {
    final AddressOutcome outcome = await _controller.enterAddress(
      widget.device.id,
      kind,
      _input.text,
    );
    if (!mounted) {
      return;
    }
    setState(() {
      _feedback = switch (outcome) {
        AddressAdded(:final String ip) => s.addressAdded(ip),
        RangeFound(:final String ip) => s.rangeFound(ip),
        RangeEmpty(:final range) => s.rangeEmpty(range.prefix),
        AddressRejected(:final RejectReason reason) => s.addressRejected(reason),
      };
      if (outcome is! AddressRejected) {
        _input.clear();
      }
    });
  }
}
