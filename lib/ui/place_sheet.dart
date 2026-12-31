// WHAT: Abfrage beim Empfang (Einstellung „Immer fragen"): Galerie, Downloads, zuletzt gewählter Ordner, anderer Ordner.  Die Wahl gilt für den ganzen Stapel desselben Absenders.
// WHY: eigene Datei: wird aus der Benachrichtigung, aus einem Hinweis bei offener App und aus dem Eingang geöffnet.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/delivery.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';

/// Wartet [itemId] noch auf einen Ort?  Dann Blatt öffnen; sonst nichts (schon erledigt).
Future<void> openPlaceSheet(BuildContext context, AppController controller, String itemId) async {
  final List<InboxEntry> waiting = await controller.node.waitingForPlace();
  final InboxEntry? entry = waiting.where((InboxEntry e) => e.itemId == itemId).firstOrNull;
  if (entry == null || !context.mounted) {
    return;
  }
  final Manifest item = entry.manifest;
  final int count = waiting
      .where(
        (InboxEntry e) =>
            noticeKey(e.manifest) == noticeKey(item) && isMedia(e.manifest) == isMedia(item),
      )
      .length;
  final Strings s = stringsOf(context);
  final String sender = controller.view?.nameOf(item.sender, entry.friendId) ?? s.unknownDevice;
  String label(SaveTarget target) => switch (target) {
    SaveToGallery() => s.placeGallery,
    SaveToDownloads() => s.placeDownloads,
    SaveToFolder(:final String folder) => s.lastFolderChoice(folderLabel(folder)),
  };
  IconData icon(SaveTarget target) => switch (target) {
    SaveToGallery() => Icons.photo_library_outlined,
    SaveToDownloads() => Icons.download_outlined,
    SaveToFolder() => Icons.folder_outlined,
  };
  // WHY `null` = „Anderer Ordner": eine Wahl, die erst eine Ordnerauswahl braucht.
  final ({SaveTarget? target})? choice = await showModalBottomSheet<({SaveTarget? target})>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext context) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: <Widget>[
          ListTile(
            title: Text(
              s.placeSheetTitle(count, sender),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          for (final SaveTarget target in placeChoices(
            controller.node.settings,
            gallery: isMedia(item) && hasGallery(controller.platform.kind),
          ))
            ListTile(
              leading: Icon(icon(target)),
              title: Text(label(target)),
              onTap: () => Navigator.of(context).pop((target: target)),
            ),
          ListTile(
            leading: const Icon(Icons.create_new_folder_outlined),
            title: Text(s.otherFolder),
            onTap: () => Navigator.of(context).pop((target: null)),
          ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) {
    return; // Weggewischt: Element wartet weiter im Eingang.
  }
  runShown(
    context,
    () => switch (choice.target) {
      null => controller.saveInOtherFolder(itemId),
      final SaveTarget target => controller.saveChosen(itemId, target),
    },
  );
}
