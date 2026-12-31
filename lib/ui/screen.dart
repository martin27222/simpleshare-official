// WHAT: Öffnet jede Unterseite (Einstellungen, Geräte, Links, …) auf dieselbe Art.
// WHY: eine Stelle: Esc und Tasten bindet die App einmal über dem Navigator (app.dart); eine eigene Route (Builder, Cupertino) hinge davon nicht ab, bliebe aber uneinheitlich – das Verbot L1 hält es so.

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/keys.dart';

/// Legt die Seite aus [builder] über die aktuelle.
Future<T?> openScreen<T>(BuildContext context, WidgetBuilder builder) =>
    Navigator.of(context).push<T>(MaterialPageRoute<T>(builder: builder));

/// Kopfzeile jeder Unterseite: der Zurück-Knopf nennt Esc im Tooltip (UX K1).
/// WHY eigener Knopf: Flutters Zurück-Knopf nimmt den Tooltip fest aus den Material-Texten.
class ScreenBar extends StatelessWidget implements PreferredSizeWidget {
  const ScreenBar({required this.title, this.actions, super.key});

  final Widget title;
  final List<Widget>? actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    leading: (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)
        ? IconButton(
            icon: const BackButtonIcon(),
            tooltip: withKey(stringsOf(context).back, AppKey.leave, Theme.of(context).platform),
            onPressed: () => Navigator.of(context).maybePop(),
          )
        : null,
    title: title,
    actions: actions,
  );
}
