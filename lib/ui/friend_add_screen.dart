// WHAT: „Freund hinzufügen“ (PLAN D45): öffnet das Fenster, sucht im WLAN, zeigt Prüfwörter zum Vergleichen.
// WHY: Fenster nur solange dieser Bildschirm offen ist: außerhalb antwortet der Port Fremden nicht.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:simpleshare/app/controller.dart';
import 'package:simpleshare/app/friends.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/friends/pair_client.dart';
import 'package:simpleshare/core/friends/pairing.dart';
import 'package:simpleshare/l10n/strings.dart';
import 'package:simpleshare/ui/common.dart';
import 'package:simpleshare/ui/screen.dart';
import 'package:simpleshare/ui/theme.dart';

void openFriendAdd(BuildContext context, AppController controller) =>
    openScreen<void>(context, (_) => FriendAddScreen(controller: controller));

class FriendAddScreen extends StatefulWidget {
  const FriendAddScreen({required this.controller, super.key});

  final AppController controller;

  @override
  State<FriendAddScreen> createState() => _FriendAddScreenState();
}

class _FriendAddScreenState extends State<FriendAddScreen> {
  /// Beim Öffnen festgehalten.  WHY: wechselt der Knoten (Server-Umzug), gehört das Fenster
  /// weiter zum alten; [dispose] schließt genau dieses (Analyze 6).
  late final FriendsService _friends = widget.controller.node.friends;
  Timer? _timer;
  List<PairPeer> _nearby = const <PairPeer>[];

  /// Geräte, mit denen gerade gekoppelt wird (über die ID, die Liste ändert sich).
  final Set<String> _pairing = <String>{};

  @override
  void initState() {
    super.initState();
    _friends.open();
    _searchInBackground();
    _timer = Timer.periodic(config.pairSearchEvery, (_) => _searchInBackground());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _friends.close();
    super.dispose();
  }

  /// Suche ohne Knopf (Start, Takt): ein Fehler geht ins Fehlerprotokoll (UX E2), nicht in eine
  /// Meldung alle 10 s.
  void _searchInBackground() => unawaited(
    _search().catchError((Object e, StackTrace stack) {
      ErrorLog.record(e, stack, flow: 'FriendAddScreen.search');
    }),
  );

  /// Läuft schon eine Suche, wartet ein weiterer Aufruf auf sie.  WHY: eine Suche kann länger als
  /// der Takt dauern; ein älterer Lauf überschriebe sonst das Ergebnis eines neueren.
  Future<void> _search() => _running ??= _searchOnce().whenComplete(() {
    _running = null;
  });

  Future<void>? _running;

  Future<void> _searchOnce() async {
    if (!_friends.window.isOpen || !_friends.canPair) {
      return;
    }
    final List<PairPeer> found = await _friends.find();
    if (mounted) {
      setState(() => _nearby = found);
    }
  }

  Future<void> _pair(PairPeer peer) async {
    setState(() => _pairing.add(peer.id));
    final bool ok;
    try {
      ok = await _friends.pair(peer);
    } finally {
      if (mounted) {
        setState(() => _pairing.remove(peer.id));
      }
    }
    if (!ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(stringsOf(context).pairFailed(peer.name))));
    }
  }

  Future<void> _confirm(PairCandidate candidate) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final String message = stringsOf(context).friendAdded(candidate.peer.name);
    if (await _friends.confirm(candidate.attempt)) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (BuildContext context, _) {
      final Strings s = stringsOf(context);
      return Scaffold(
        appBar: ScreenBar(
          title: Text(s.friendAdd),
          actions: <Widget>[
            BusyButton(
              icon: Icons.refresh,
              work: _search,
              builder: (BuildContext context, Widget icon, VoidCallback? onPressed) =>
                  IconButton(tooltip: s.pairSearch, icon: icon, onPressed: onPressed),
            ),
          ],
        ),
        body: PageBody(children: _content(context, s)),
      );
    },
  );

  List<Widget> _content(BuildContext context, Strings s) {
    final List<PairCandidate> candidates = _friends.window.candidates;
    final Set<String> shown = candidates.map((PairCandidate c) => c.peer.id).toSet();
    return <Widget>[
      Text(s.pairHowTo(_friends.node.identity.name)),
      if (!_friends.canPair) ...<Widget>[
        const SizedBox(height: Gap.s),
        Text(s.pairUnavailable, style: TextStyle(color: Theme.of(context).colorScheme.error)),
      ],
      if (!_friends.window.isOpen) ...<Widget>[
        const SizedBox(height: Gap.s),
        Text(s.pairExpired),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () {
              _friends.open();
              _searchInBackground();
            },
            child: Text(s.pairReopen),
          ),
        ),
      ],
      for (final PairCandidate candidate in candidates) _candidateCard(context, s, candidate),
      SectionTitle(s.pairNearby),
      if (_nearby.isEmpty) Text(s.pairNoneNearby),
      for (final PairPeer peer in _nearby.where((PairPeer p) => !shown.contains(p.id)))
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.person_add_alt),
          title: Text(peer.name),
          trailing: _pairing.contains(peer.id)
              ? const SizedBox.square(
                  dimension: Gap.l,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.chevron_right),
          onTap: _pairing.contains(peer.id) ? null : () => runShown(context, () => _pair(peer)),
        ),
    ];
  }

  Widget _candidateCard(BuildContext context, Strings s, PairCandidate candidate) => Card(
    child: Padding(
      padding: const EdgeInsets.all(Gap.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(candidate.peer.name, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: Gap.s),
          Text(s.pairCompare),
          const SizedBox(height: Gap.xs),
          SelectableText(
            '${s.pairWordsLabel}: ${candidate.words}',
            key: ValueKey<String>('pair-words-${candidate.attempt}'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: Gap.s),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: Gap.s,
            children: <Widget>[
              TextButton(
                key: ValueKey<String>('pair-no-${candidate.attempt}'),
                onPressed: () => _friends.reject(candidate.attempt),
                child: Text(s.pairNoMatch),
              ),
              FilledButton(
                key: ValueKey<String>('pair-yes-${candidate.attempt}'),
                onPressed: () => runShown(context, () => _confirm(candidate)),
                child: Text(s.pairMatch),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
