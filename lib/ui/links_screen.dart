// WHAT: „Meine Links" (PLAN_PUBLIC_LINKS L7, L8): neue Links anlegen, gültige kopieren, teilen, widerrufen.
// WHY: eigener Bildschirm: Links leben länger als ein Senden und werden später erneut verschickt.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/activity_list.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/qr_view.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/problems.dart';
import 'package:simpleshare/ui/theme.dart';
import 'package:simpleshare/ui/undo.dart';

void openLinks(BuildContext context, AppController controller) =>
    openScreen<void>(context, (_) => LinksScreen(controller: controller));

/// Nach dem Hochladen: Link steht schon in der Zwischenablage; hier sichtbar und teilbar.
Future<void> showLinkReady(BuildContext context, AppController controller, LinkRecord record) =>
    _showLink(
      context,
      controller,
      record,
      stringsOf(context).linkReady(formatTime(record.expiresAt)),
    );

/// Link als QR-Code + Text.  WHY QR: wer daneben steht, scannt ihn – kein Messenger nötig (wie beim
/// WLAN-Teilen, D42).
Future<void> _showLink(
  BuildContext context,
  AppController controller,
  LinkRecord record,
  String title,
) {
  final Strings s = stringsOf(context);
  return showDialog<void>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            QrView(data: record.link),
            const SizedBox(height: Gap.m),
            SelectableText(record.link),
          ],
        ),
      ),
      actions: <Widget>[
        if (controller.canShareLinks)
          TextButton(
            onPressed: () => runShown(context, () => controller.shareLink(record)),
            child: Text(s.share),
          ),
        FilledButton(onPressed: () => Navigator.of(context).pop(), child: Text(s.ok)),
      ],
    ),
  );
}

class LinksScreen extends StatefulWidget {
  const LinksScreen({required this.controller, super.key});

  final AppController controller;

  @override
  State<LinksScreen> createState() => _LinksScreenState();
}

class _LinksScreenState extends State<LinksScreen> {
  late Future<List<LinkRecord>> _links = _load();
  bool _wasRunning = false;

  AppController get _controller => widget.controller;

  Future<List<LinkRecord>> _load() async =>
      _controller.node.links.configured ? _controller.links() : const <LinkRecord>[];

  @override
  void initState() {
    super.initState();
    _wasRunning = _controller.linkJob != null;
    _controller.addListener(_onChange);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChange);
    super.dispose();
  }

  /// Ein Link ist fertig (oder gescheitert) → Liste neu lesen.
  void _onChange() {
    final bool running = _controller.linkJob != null;
    if (_wasRunning && !running) {
      _reload();
    }
    _wasRunning = running;
  }

  void _reload() => setState(() => _links = _load());

  String _revokeKey(LinkRecord record) => 'revoke:${record.linkId}';

  /// Widerrufen ohne Rückfrage: sofort ausgeblendet, 5 s „Rückgängig", dann widerrufen (UX D1).
  void _revoke(Strings s, LinkRecord record) => UndoScope.of(context).schedule(
    context,
    key: _revokeKey(record),
    message: s.linkRevoked(record.name),
    run: () async {
      await _controller.revokeLink(record);
      if (mounted) {
        _reload();
      }
    },
  );

  @override
  Widget build(BuildContext context) {
    final Strings s = stringsOf(context);
    final bool configured = _controller.node.links.configured;
    return Scaffold(
      appBar: ScreenBar(title: Text(s.myLinks)),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (BuildContext context, _) {
          final bool idle = configured && _controller.linkJob == null;
          return PageBody(
            children: <Widget>[
              if (!configured) Text(s.linkNotSetUp),
              if (_controller.linkJob case final LinkJob job) LinkJobTile(job: job),
              FilledButton.icon(
                onPressed: idle ? () => runShown(context, _controller.linkFromPicker) : null,
                icon: const Icon(Icons.upload_file),
                label: Text(s.linkFiles),
              ),
              const SizedBox(height: Gap.s),
              FilledButton.tonalIcon(
                onPressed: idle ? () => runShown(context, _controller.linkFromClipboard) : null,
                icon: const Icon(Icons.content_paste_go),
                label: Text(s.linkClipboard),
              ),
              SectionTitle(s.myLinks),
              FutureBuilder<List<LinkRecord>>(
                future: _links,
                builder: (BuildContext context, AsyncSnapshot<List<LinkRecord>> snap) =>
                    _list(context, s, snap),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _list(BuildContext context, Strings s, AsyncSnapshot<List<LinkRecord>> snap) {
    if (snap.hasError) {
      return Text(problemText(s, snap.error!, snap.stackTrace!, flow: 'links'));
    }
    final UndoQueue undo = UndoScope.of(context);
    final List<LinkRecord>? links = snap.data
        ?.where((LinkRecord r) => !undo.isPending(_revokeKey(r)))
        .toList();
    if (links == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (links.isEmpty) {
      return Text(s.noLinks);
    }
    return Column(
      children: <Widget>[
        for (final LinkRecord record in links)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.link),
            title: Text(record.name),
            subtitle: Text(s.linkLine(s.bytes(record.size), formatTime(record.expiresAt))),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  tooltip: s.copy,
                  icon: const Icon(Icons.copy),
                  onPressed: () => runShown(context, () async {
                    await _controller.copyLink(record);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(s.linkCopied)));
                    }
                  }),
                ),
                IconButton(
                  tooltip: s.linkQr,
                  icon: const Icon(Icons.qr_code),
                  onPressed: () => unawaited(_showLink(context, _controller, record, record.name)),
                ),
                if (_controller.canShareLinks)
                  IconButton(
                    tooltip: s.share,
                    icon: const Icon(Icons.share),
                    onPressed: () => runShown(context, () => _controller.shareLink(record)),
                  ),
                IconButton(
                  tooltip: _controller.canRevoke(record) ? s.revoke : s.linkElsewhere,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: _controller.canRevoke(record) ? () => _revoke(s, record) : null,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
