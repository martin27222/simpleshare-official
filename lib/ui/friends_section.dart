// WHAT: Abschnitt „Freunde“ im Geräte-Bildschirm (PLAN D45): umbenennen, entfernen, hinzufügen.
// WHY: eigene Datei: Freunde gehören nicht zur Gruppe; der Geräte-Bildschirm bindet nur ein.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/crypto/wordcode.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/friend_add_screen.dart';
import 'package:simpleshare/ui/theme.dart';
import 'package:simpleshare/ui/undo.dart';

/// Überschrift, Freunde (ohne die, deren Entfernen gerade auf Ablauf wartet), Knopf „hinzufügen“.
List<Widget> friendsSection(BuildContext context, AppController controller, List<Friend> friends) {
  final Strings s = stringsOf(context);
  final List<Friend> shown = friends
      .where((Friend f) => !UndoScope.of(context).isPending(_removeKey(f.id)))
      .toList();
  return <Widget>[
    SectionTitle(s.friends),
    if (shown.isEmpty) Text(s.noFriends),
    for (final Friend friend in shown) _FriendCard(controller: controller, friend: friend),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        key: const ValueKey<String>('friend-add'),
        icon: const Icon(Icons.person_add_alt),
        label: Text(s.friendAdd),
        onPressed: () => openFriendAdd(context, controller),
      ),
    ),
  ];
}

String _removeKey(String friendId) => 'friend:$friendId';

class _FriendCard extends StatelessWidget {
  const _FriendCard({required this.controller, required this.friend});

  final AppController controller;
  final Friend friend;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(friend.device.name, style: Theme.of(context).textTheme.titleMedium),
            Text(
              '${s.platformName(friend.device.platform)} · ${s.checkCodeLabel}: '
              '${verificationCode(friend.device.publicKey)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            SwitchListTile(
              key: ValueKey<String>('friend-always-${friend.id}'),
              contentPadding: EdgeInsets.zero,
              title: Text(s.alwaysAccept),
              subtitle: Text(s.alwaysAcceptHint),
              value: friend.alwaysAccept,
              onChanged: (bool v) =>
                  runShown(context, () => controller.node.friends.setAlwaysAccept(friend.id, v)),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: Gap.s,
              children: <Widget>[
                TextButton(
                  key: ValueKey<String>('friend-rename-${friend.id}'),
                  onPressed: () => _rename(context),
                  child: Text(s.friendRename),
                ),
                TextButton(
                  key: ValueKey<String>('friend-remove-${friend.id}'),
                  onPressed: () => _remove(context),
                  child: Text(
                    s.friendRemove,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context) async {
    final String? name = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => FriendNameDialog(initial: friend.device.name),
    );
    if (name == null || !context.mounted) {
      return;
    }
    runShown(context, () => controller.node.friends.rename(friend.id, name));
  }

  /// Sofort ausgeblendet, 5 s Rückgängig, dann entfernt (UX D1).
  void _remove(BuildContext context) => UndoScope.of(context).schedule(
    context,
    key: _removeKey(friend.id),
    message: stringsOf(context).friendRemoved(friend.device.name),
    run: () => controller.node.friends.remove(friend.id),
  );
}

/// Neuer Name für einen Freund.  Enter = Speichern, Esc = Abbrechen (Dialog).
class FriendNameDialog extends StatefulWidget {
  const FriendNameDialog({required this.initial, super.key});

  final String initial;

  @override
  State<FriendNameDialog> createState() => _FriendNameDialogState();
}

class _FriendNameDialogState extends State<FriendNameDialog> {
  late final TextEditingController _name = TextEditingController(text: widget.initial);
  bool _invalid = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    try {
      Navigator.of(context).pop(checkDeviceName(_name.text.trim()));
    } on FormatException {
      setState(() => _invalid = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return AlertDialog(
      title: Text(s.friendRename),
      content: TextField(
        key: const ValueKey<String>('friend-name-field'),
        controller: _name,
        autofocus: true,
        decoration: InputDecoration(
          labelText: s.friendNameLabel,
          errorText: _invalid ? s.friendNameInvalid : null,
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.cancel)),
        FilledButton(
          key: const ValueKey<String>('friend-name-save'),
          onPressed: _submit,
          child: Text(s.friendSave),
        ),
      ],
    );
  }
}
