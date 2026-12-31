// WHAT: Kleine Helfer, die mehrere Bildschirme teilen: Texte der aktuellen Sprache, Uhrzeit, Fehler zeigen.
// WHY: sonst stünde dieselbe Zeile in jedem Bildschirm (Constitution: DRY).

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/logs.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/problems.dart';
import 'package:simpleshare/ui/theme.dart';

Strings stringsOf(BuildContext context) =>
    stringsForLanguage(Localizations.localeOf(context).languageCode);

String _two(int n) => n.toString().padLeft(2, '0');

/// Ortszeit; heute nur die Uhrzeit, sonst mit Datum.
String formatTime(DateTime time, {DateTime? now}) {
  final DateTime local = time.toLocal();
  final DateTime today = (now ?? DateTime.now()).toLocal();
  final String clock = '${_two(local.hour)}:${_two(local.minute)}';
  final bool sameDay =
      local.year == today.year && local.month == today.month && local.day == today.day;
  return sameDay ? clock : '${_two(local.day)}.${_two(local.month)}. $clock';
}

/// Lesbarer Name eines Ordners aus seiner Kennung.  Android: `content://…/tree/primary:Pictures%2FX`
/// → `Pictures/X`.  Andere Kennungen (Pfade) bleiben, nur entschlüsselt.
String folderLabel(String folder) {
  final String decoded = Uri.decodeFull(folder);
  final int tree = decoded.lastIndexOf('/tree/');
  if (tree < 0) {
    return decoded;
  }
  final String document = decoded.substring(tree + '/tree/'.length);
  final int colon = document.indexOf(':');
  return colon < 0 ? document : document.substring(colon + 1);
}

/// Führt [work] aus; ein Fehler erscheint als Leiste am unteren Rand statt unbemerkt zu bleiben.
void runShown(BuildContext context, Future<void> Function() work) =>
    unawaited(_shown(context, work));

/// Wie [runShown], aber abwartbar (z. B. für ein Symbol, das sich währenddessen dreht).
/// WHY Ablauf = Widget-Typ: nennt im Fehlerprotokoll den Bildschirm, ohne jeden Aufrufer zu ändern.
Future<void> _shown(BuildContext context, Future<void> Function() work) => runShownBy(
  ScaffoldMessenger.of(context),
  stringsOf(context),
  context.widget.runtimeType.toString(),
  work,
);

/// Wie [runShown], für Abläufe, die ihren Bildschirm überdauern (Rückgängig, UX D1).
Future<void> runShownBy(
  ScaffoldMessengerState messenger,
  Strings s,
  String flow,
  Future<void> Function() work,
) => work().then<void>(
  (_) {},
  onError: (Object e, StackTrace stack) => showProblem(messenger, s, e, stack, flow: flow),
);

/// Zeigt [error] als Leiste: Eingabefehler ohne, echte Fehler mit Nummer (UX E1, E3).
void showProblem(
  ScaffoldMessengerState messenger,
  Strings s,
  Object error,
  StackTrace stack, {
  required String flow,
}) => messenger.showSnackBar(SnackBar(content: Text(problemText(s, error, stack, flow: flow))));

/// Knopf, dessen Symbol sich dreht, solange [work] läuft; währenddessen ist er gesperrt.
/// [builder] bekommt das (drehende) Symbol und den Druck-Rückruf (`null` = läuft gerade).
/// WHY eigener Zustand je Knopf: zeigt genau, dass DIESER Auftrag läuft – nicht der Takt-Abruf.
class BusyButton extends StatefulWidget {
  const BusyButton({required this.icon, required this.work, required this.builder, super.key});

  final IconData icon;
  final Future<void> Function() work;
  final Widget Function(BuildContext context, Widget icon, VoidCallback? onPressed) builder;

  @override
  State<BusyButton> createState() => _BusyButtonState();
}

class _BusyButtonState extends State<BusyButton> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: spinPeriod);

  bool get _busy => _spin.isAnimating;

  Future<void> _run() async {
    setState(() => unawaited(_spin.repeat()));
    try {
      await _shown(context, widget.work);
    } finally {
      if (mounted) {
        setState(() => _spin.reset());
      }
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    RotationTransition(turns: _spin, child: Icon(widget.icon)),
    _busy ? null : () => unawaited(_run()),
  );
}

/// Inhalt mittig mit begrenzter Breite und Rand.
class PageBody extends StatelessWidget {
  const PageBody({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: contentMaxWidth),
      child: ListView(padding: const EdgeInsets.all(Gap.m), children: children),
    ),
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: Gap.l, bottom: Gap.s),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );
}

/// Kopiert das Fehlerprotokoll (schon geschwärzt) in die Zwischenablage (Constitution
/// § Fehlerprotokoll: „exportierbar").
class CopyErrorLogButton extends StatelessWidget {
  const CopyErrorLogButton({required this.controller, super.key});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    return OutlinedButton(
      onPressed: () => runShown(context, () async {
        final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
        await controller.platform.setClipboardText(
          logReport(
            ErrorLog.export(),
            version: config.appVersion,
            device: controller.platform.kind,
          ),
        );
        messenger.showSnackBar(SnackBar(content: Text(s.errorLogCopied)));
      }),
      child: Text(s.copyErrorLog),
    );
  }
}

/// Knopfzeile (UX M1, L4): Hauptknopf zuerst, daneben z. B. „Abbrechen".  Am Handy teilen sich die
/// Knöpfe die volle Breite, am Desktop sind sie so schmal wie ihr Inhalt ([fullWidthButtons]).
class ButtonRow extends StatelessWidget {
  const ButtonRow({required this.children, super.key});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => fullWidthButtons(Theme.of(context).platform)
      ? Row(
          children: <Widget>[
            for (final (int i, Widget child) in children.indexed) ...<Widget>[
              if (i > 0) const SizedBox(width: Gap.s),
              Expanded(child: child),
            ],
          ],
        )
      : Wrap(spacing: Gap.s, runSpacing: Gap.s, children: children);
}

/// Selten genutzte Felder hinter einem Link, der sie nennt (UX F4).  Offen, sobald ein Wert gesetzt
/// ist ([hasValue]), und bleibt dann offen – auch wenn er wieder auf den Standard geht.
/// WHY offen bleiben: sonst klappte der Abschnitt unter dem Finger weg.
class FoldSection extends StatefulWidget {
  const FoldSection({
    required this.label,
    required this.hasValue,
    required this.children,
    super.key,
  });

  final String label;
  final bool hasValue;
  final List<Widget> children;

  @override
  State<FoldSection> createState() => _FoldSectionState();
}

class _FoldSectionState extends State<FoldSection> {
  late bool _open = widget.hasValue;

  @override
  void didUpdateWidget(FoldSection old) {
    super.didUpdateWidget(old);
    if (widget.hasValue) {
      _open = true;
    }
  }

  @override
  Widget build(BuildContext context) => _open
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children)
      : Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => setState(() => _open = true),
            icon: const Icon(Icons.expand_more),
            label: Text(widget.label),
          ),
        );
}

/// Einstellung mit Auswahl rechts; ist die Zeile zu schmal, steht die Auswahl unter dem Titel
/// (UX R1).  WHY: in einem schmalen Fenster nahm die Auswahl sonst die ganze Zeile ein, der Titel
/// hatte keinen Platz mehr (gemessen bei 320 px).
class ChoiceTile extends StatelessWidget {
  const ChoiceTile({
    required this.title,
    required this.trailing,
    this.subtitle,
    this.contentPadding,
    super.key,
  });

  final Widget title;
  final Widget? subtitle;
  final Widget trailing;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (BuildContext context, BoxConstraints constraints) =>
        constraints.maxWidth >= choiceTileMinWidth
        ? ListTile(
            contentPadding: contentPadding,
            title: title,
            subtitle: subtitle,
            trailing: trailing,
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              ListTile(contentPadding: contentPadding, title: title, subtitle: subtitle),
              // WHY verkleinern statt abschneiden: die Auswahl zeichnet ihren Text selbst; ist ihr
              // längster Eintrag breiter als die Zeile, liefe er sonst über den Rand.
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: FittedBox(fit: BoxFit.scaleDown, child: trailing),
              ),
            ],
          ),
  );
}
