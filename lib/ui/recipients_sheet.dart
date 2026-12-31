// WHAT: Empfängerliste (PLAN D6): ein Tipp auf ein Gerät, „Alle" oder „Link für andere" (D33) sendet sofort; darunter fest das Häkchen „Als ZIP senden" (D43).  Freunde nur, solange erreichbar (D45).
// WHY: als Blatt von unten: schließt sich mit einer Wischbewegung = abbrechen.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/theme.dart';

/// Auswahl in der Empfängerliste.  [zip] = Häkchen „Als ZIP senden" (D43).
sealed class RecipientPick {
  const RecipientPick({required this.zip});

  final bool zip;
}

final class PickTarget extends RecipientPick {
  const PickTarget(this.target, {required super.zip});

  final SendTarget target;
}

/// „Link für andere" (PLAN_PUBLIC_LINKS).
final class PickLink extends RecipientPick {
  const PickLink({required super.zip});
}

/// „Person in der Nähe" (PLAN D42).
final class PickBrowser extends RecipientPick {
  const PickBrowser({required super.zip});
}

/// Freunde, die gerade direkt erreichbar sind, nach Name.  WHY nur diese: an Freunde geht nur der
/// Direktweg (PLAN D45 E8); ein Freund außer Reichweite wäre ein Ziel, das nichts tut.
List<Friend> onlineFriends(Iterable<Friend> friends, Map<String, List<DirectRoute>> routes) =>
    friends.where((Friend f) => (routes[f.id] ?? const <DirectRoute>[]).isNotEmpty).toList()
      ..sort((Friend a, Friend b) => a.device.name.compareTo(b.device.name));

class RecipientsSheet extends StatefulWidget {
  const RecipientsSheet({required this.controller, super.key});

  final AppController controller;

  @override
  State<RecipientsSheet> createState() => _RecipientsSheetState();
}

class _RecipientsSheetState extends State<RecipientsSheet> {
  /// WHY jedes Mal aus: meist geht es um einzelne Fotos; ein gemerktes Häkchen packte sonst
  /// unbemerkt auch die nächste Auswahl.
  bool _zip = false;

  /// Anzahl beim Öffnen.  WHY fest: nach dem Tipp leert sich die Auswahl, das Häkchen soll beim
  /// Zuklappen nicht verschwinden.
  late final int _count = widget.controller.pendingSend?.itemIds.length ?? 0;

  AppController get controller => widget.controller;

  /// WHY beim Tipp neu geprüft: ersetzt ein neues Teilen die Auswahl bei offenem Blatt (z. B. mit
  /// nur einer Datei), darf ein früher gesetztes Häkchen sie nicht packen.
  bool get _zipNow => _zip && (controller.pendingSend?.itemIds.length ?? 0) > 1;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, _) {
      final Strings s = stringsOf(context);
      final String self = controller.node.identity.deviceId;
      final List<TrustedDevice> others =
          (controller.view?.trust.devices.values ?? const <TrustedDevice>[])
              .where((TrustedDevice d) => d.id != self)
              .toList()
            ..sort((TrustedDevice a, TrustedDevice b) => a.name.compareTo(b.name));
      final bool configured = controller.node.links.configured;
      final Map<String, List<DirectRoute>> routes = controller.node.reachability.routes();
      final List<Friend> friends = onlineFriends(
        controller.view?.friends ?? const <Friend>[],
        routes,
      );
      void pick(RecipientPick p) => Navigator.of(context).pop(p);
      Future<void> openNearby() async {
        final RecipientPick? p = await showDialog<RecipientPick>(
          context: context,
          builder: (_) => _NearbyDialog(controller: controller, zip: () => _zipNow),
        );
        if (p != null && context.mounted) {
          pick(p);
        }
      }

      // WHY Häkchen außerhalb der Liste: bleibt bei vielen Geräten sichtbar (scrollt nicht weg);
      // Abstand nach unten, damit der Daumen nicht die Gestenleiste des Systems trifft.
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Gap.m),
                    child: Text(s.chooseRecipient, style: Theme.of(context).textTheme.titleMedium),
                  ),
                  // WHY ohne Konto kein Hinweis: eigene Geräte gibt es dort nicht; was zu Freunden
                  // fehlt, sagt „Freunde / In der Nähe".
                  if (controller.hasServer && others.isEmpty && friends.isEmpty)
                    Padding(padding: const EdgeInsets.all(Gap.m), child: Text(s.noOtherDevices)),
                  for (final TrustedDevice device in others)
                    ListTile(
                      leading: const Icon(Icons.devices),
                      title: Text(device.name),
                      subtitle: (routes[device.id] ?? const <DirectRoute>[]).isEmpty
                          ? null
                          : Text(s.reachableDirect),
                      onTap: () =>
                          pick(PickTarget(SendToDevices(<String>[device.id]), zip: _zipNow)),
                    ),
                  if (others.length > 1)
                    ListTile(
                      leading: const Icon(Icons.groups),
                      title: Text(s.everyone),
                      onTap: () => pick(PickTarget(const SendToAll(), zip: _zipNow)),
                    ),
                  for (final Friend friend in friends) _friendTile(friend, () => _zipNow, pick),
                  // WHY immer da: führt auch ohne Freund in der Nähe zum Hinweis bzw. zum Browser.
                  ListTile(
                    leading: const Icon(Icons.people),
                    title: Text(s.friendsNearby),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => unawaited(openNearby()),
                  ),
                  const Divider(),
                  // WHY ohne Konto weg: Links brauchen WebDAV, einrichten ginge nirgends (E3).
                  if (controller.hasServer)
                    ListTile(
                      leading: const Icon(Icons.link),
                      title: Text(s.shareAsLink),
                      subtitle: Text(configured ? s.shareAsLinkHint : s.linkNotSetUp),
                      enabled: configured,
                      onTap: () => pick(PickLink(zip: _zipNow)),
                    ),
                ],
              ),
            ),
            if (_count > 1) ...<Widget>[
              const Divider(),
              CheckboxListTile(
                key: const Key('sendAsZip'),
                controlAffinity: ListTileControlAffinity.leading,
                value: _zip,
                title: Text(s.sendAsZip),
                subtitle: Text(s.sendAsZipHint(_count)),
                onChanged: (bool? v) => setState(() => _zip = v ?? false),
              ),
              const SizedBox(height: Gap.m),
            ],
          ],
        ),
      );
    },
  );
}

/// Ein Freund als Ziel.  WHY ohne Häkchen-Sonderfall: zip erzwingt `chooseRecipient` (je Freund nur
/// ein offenes Element).
Widget _friendTile(Friend friend, bool Function() zip, void Function(RecipientPick) pick) =>
    ListTile(
      leading: const Icon(Icons.person),
      title: Text(friend.device.name),
      onTap: () => pick(PickTarget(SendToFriend(friend.id), zip: zip())),
    );

/// „Freunde / In der Nähe": Freunde in Reichweite und „Person in der Nähe" (D42).
/// WHY [zip] als Funktion: das Häkchen im Blatt gilt zum Zeitpunkt des Tipps (`_zipNow`).
class _NearbyDialog extends StatelessWidget {
  const _NearbyDialog({required this.controller, required this.zip});

  final AppController controller;
  final bool Function() zip;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, _) {
      final Strings s = stringsOf(context);
      final List<Friend> all = controller.view?.friends ?? const <Friend>[];
      final List<Friend> friends = onlineFriends(all, controller.node.reachability.routes());
      void pick(RecipientPick p) => Navigator.of(context).pop(p);
      return SimpleDialog(
        title: Text(s.friendsNearby),
        children: <Widget>[
          for (final Friend friend in friends) _friendTile(friend, zip, pick),
          if (friends.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
              child: Text(all.isEmpty ? s.noFriendsToSend : s.noFriendOnline),
            ),
          if (controller.canUseBrowser)
            ListTile(
              leading: const Icon(Icons.wifi_tethering),
              title: Text(s.browserSend),
              subtitle: Text(s.browserSendHint),
              onTap: () => pick(PickBrowser(zip: zip())),
            ),
        ],
      );
    },
  );
}
