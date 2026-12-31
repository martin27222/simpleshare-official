// WHAT: Freunde in der App (PLAN D45): Fenster „Freund hinzufügen“, Suche, Kopplung, Freundesliste.
// WHY: eigene Datei: die Oberfläche ruft nur diese wenigen Funktionen; wie der Kern (`core/friends`) zusammengesteckt ist, steht nur hier.

import 'dart:async';
import 'dart:io';

import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/ports.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/pair_client.dart';
import 'package:simpleshare/core/friends/pair_window.dart';
import 'package:simpleshare/core/friends/pairing.dart';
import 'package:simpleshare/core/protocol/models.dart';

class FriendsService {
  FriendsService({required this.node, required this.book})
    : window = PairWindow(
        identity: node.identity,
        store: node.store,
        friends: book,
        clock: node.clock,
      );

  final AppNode node;
  final FriendBook book;
  final PairWindow window;

  /// Kann gerade gekoppelt werden?  Nur über einen offenen Port im WLAN (PLAN D45, E7).
  /// WHY so: ohne offenen Port findet der andere dieses Gerät nicht.
  bool get canPair =>
      node.receivePort != null &&
      node.listening.any((String ip) => node.policy.kindOfText(ip) == AddressKind.lan);

  /// Bildschirm „Freund hinzufügen“ geöffnet.  Erneut: Frist beginnt neu.
  void open() => window.open();

  /// Bildschirm geschlossen: alle offenen Versuche und Ergebnisse verwerfen.
  void close() => window.close();

  /// Sucht in den eigenen WLANs (/24) Geräte mit offenem Fenster.  Eigene Geräte fehlen.
  Future<List<PairPeer>> find() async {
    final List<String> own = node.ownAddresses
        .where((InternetAddress a) => node.policy.kindOf(a) == AddressKind.lan)
        .map((InternetAddress a) => a.address)
        .toList();
    final List<DirectRoute> routes = <DirectRoute>[
      for (final String ip in node.policy.scanTargets(own, exclude: own.toSet()))
        for (final int port in standardPorts(config.directDefaultPort))
          DirectRoute(ip: ip, port: port, kind: AddressKind.lan),
    ];
    final List<PairPeer> found = await findPairable(node.client, routes);
    final List<PairPeer> open = <PairPeer>[];
    for (final PairPeer peer in found) {
      if (!await window.isTaken(peer.id)) {
        open.add(peer);
      }
    }
    return open;
  }

  /// Koppelt mit [peer] (Nutzer hat ihn getippt).  `false` = gescheitert; Ergebnis sonst in
  /// [PairWindow.candidates].
  Future<bool> pair(PairPeer peer) async {
    // WHY vorher: schließt und öffnet der Nutzer den Bildschirm während des Versuchs, gehört das
    // Ergebnis nicht in das neue Fenster.
    final int generation = window.generation;
    final PairCandidate? candidate = await pairWith(
      client: node.client,
      identity: node.identity,
      peer: peer,
    );
    return candidate != null && await window.add(candidate, generation);
  }

  /// „Stimmt überein“: Freund speichern.  `false` = Ergebnis nicht mehr da (Fenster zu).
  /// Scheitert das Speichern (voll, Speicherfehler), bleibt das Ergebnis stehen.
  Future<bool> confirm(String attempt) async {
    final PairCandidate? candidate = window.candidateFor(attempt);
    if (candidate == null) {
      return false;
    }
    await book.add(
      Friend(
        device: candidate.peer,
        master: candidate.master,
        addedAt: node.clock(),
        alwaysAccept: false,
        pairedBy: node.identity.deviceId,
        devices: const <TrustedDevice>[],
        devicesAt: null,
      ),
    );
    window.take(attempt);
    unawaited(node.shareFriends());
    return true;
  }

  /// „Stimmt nicht“: Ergebnis verwerfen.
  void reject(String attempt) => window.take(attempt);

  Future<List<Friend>> all() => book.all();

  Future<void> rename(String id, String name) async {
    await book.rename(id, name);
    unawaited(node.shareFriends());
  }

  /// Schalter „Immer annehmen“ (Plan F_freunde E10, E11).
  Future<void> setAlwaysAccept(String id, bool value) async {
    await book.setAlwaysAccept(id, value);
    // WHY zustellen: was schon wartet, gilt mit „Immer annehmen“ als angenommen.
    await node.deliverWaiting();
    unawaited(node.shareFriends());
  }

  Future<void> remove(String id) async {
    await book.remove(id);
    unawaited(node.shareFriends());
  }
}
