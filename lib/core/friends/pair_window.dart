// WHAT: Fenster „Freund hinzufügen“: offene Versuche (Seite R) und Ergebnisse beider Seiten (PLAN D45).
// WHY: ein Objekt für beide Rollen: die Oberfläche zeigt eine Liste, gleich wer getippt hat, und je Gerät gilt höchstens ein Ergebnis (`_place`).

import 'dart:async';
import 'dart:typed_data';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/x25519.dart';
import 'package:simpleshare/core/direct/wire.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/pairing.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';

const String _tag = 'pair-window';

/// Antwort auf einen Schritt am Port.
sealed class PairAnswer {
  const PairAnswer();
}

final class PairReply extends PairAnswer {
  const PairReply(this.body);

  final Uint8List body;
}

/// Trennen ohne Antwort, kein Fehlversuch: Fenster zu, voll, Gerät schon bekannt.
/// WHY nicht zählen: das passiert auch echten Geräten; gezählt sperrte es deren Adresse (D26).
final class PairRefused extends PairAnswer {
  const PairRefused();
}

/// Trennen und als Fehlversuch zählen: falsches Commitment, fremde Signatur, unlesbar.
final class PairRejected extends PairAnswer {
  const PairRejected();
}

/// Schritt 1 ist da, Schritt 3 steht aus.
class _Attempt {
  _Attempt(this.eph, this.commitment, this.address, this.at);

  final EphemeralKey eph;
  final Uint8List commitment;
  final String address;
  final DateTime at;
}

class PairWindow {
  PairWindow({
    required this.identity,
    required this.store,
    required this.friends,
    required this.clock,
  });

  final Identity identity;
  final LocalStore store;
  final FriendBook friends;
  final Clock clock;

  /// `true` = [deviceId] kann hier nicht (neu) Freund werden: dieses Gerät selbst, eines der
  /// Gruppe oder schon ein gekoppelter Freund.  WHY Freund: erneutes Koppeln, das nur eine Seite
  /// bestätigt, ließe beide mit verschiedenen Schlüsseln zurück; und ein Fremder mit derselben ID
  /// könnte den Freund ersetzen.  Neu koppeln = erst entfernen.  WHY nur gekoppelte, nicht
  /// gemeldete Geräte: die Kopplung beweist den Schlüssel, eine Meldung nicht; sonst sperrte ein
  /// Freund mit einer gemeldeten fremden ID dieses Gerät vom Koppeln aus (Fable F2).
  Future<bool> isTaken(String deviceId) async =>
      deviceId == identity.deviceId ||
      ((await store.trust())?.devices.containsKey(deviceId) ?? false) ||
      await friends.byId(deviceId) != null;

  final StreamController<void> _changes = StreamController<void>.broadcast();
  final Map<String, _Attempt> _attempts = <String, _Attempt>{};
  final List<PairCandidate> _candidates = <PairCandidate>[];
  DateTime? _until;
  Timer? _expiry;

  /// Laufende `reveal` (Versuch schon entnommen, Ergebnis noch nicht da).  Zählt für die Grenze.
  int _revealing = 0;

  /// Zählt jedes [close].  WHY: ein Versuch, der während eines `await` geschlossen wurde, darf
  /// danach nichts mehr eintragen (Sperre muss über die Wartezeit gelten).
  int _generation = 0;

  /// Stand für einen eigenen Versuch: vor dem Koppeln lesen, an [add] übergeben.
  int get generation => _generation;

  /// Etwas Sichtbares hat sich geändert (Ergebnis da, Fenster abgelaufen).
  Stream<void> get changes => _changes.stream;

  /// Antwortet der Port gerade auf `/v1/pair/*`?
  bool get isOpen {
    final DateTime? until = _until;
    return until != null && clock().isBefore(until);
  }

  /// Ergebnisse, die auf „Stimmt überein / Stimmt nicht“ warten.
  List<PairCandidate> get candidates => List<PairCandidate>.unmodifiable(_candidates);

  PairCandidate? candidateFor(String attempt) {
    final int at = _candidates.indexWhere((PairCandidate c) => c.attempt == attempt);
    return at < 0 ? null : _candidates[at];
  }

  /// Öffnet das Fenster für `config.pairWindow` (erneut: Frist beginnt neu).  Ergebnisse bleiben.
  /// Der Zeitgeber meldet nur eine Änderung; ob offen, sagt [isOpen] über [clock].
  void open() {
    _until = clock().add(config.pairWindow);
    _expiry?.cancel();
    _expiry = Timer(config.pairWindow, () => _changes.add(null));
    _changes.add(null);
  }

  /// Bildschirm zu: alle Versuche und Ergebnisse verwerfen (Schlüssel inklusive).
  void close() {
    _generation++;
    _until = null;
    _expiry?.cancel();
    _attempts.clear();
    _candidates.clear();
    _changes.add(null);
  }

  /// Ergebnis eines eigenen Versuchs (Seite I) eintragen; [generation] = [this.generation] vor dem
  /// Versuch.  `true` = für dieses Gerät steht jetzt ein Ergebnis in der Liste (dieses oder ein
  /// vorrangiges, s. [_place]).  WHY ohne Grenze: eigene Versuche löst nur der Nutzer aus.
  Future<bool> add(PairCandidate candidate, int generation) async {
    final bool taken = await isTaken(candidate.peer.id);
    if (taken || generation != _generation || !isOpen) {
      return false;
    }
    _place(candidate);
    return true;
  }

  /// Nimmt das Ergebnis aus der Liste (nach „Stimmt überein“ oder „Stimmt nicht“).
  PairCandidate? take(String attempt) {
    final PairCandidate? candidate = candidateFor(attempt);
    if (candidate != null) {
      _candidates.remove(candidate);
      _changes.add(null);
    }
    return candidate;
  }

  /// Je Gerät höchstens ein Ergebnis.  Tippen beide gleichzeitig, gilt auf beiden Seiten der
  /// Versuch, dessen I die kleinere Geräte-ID hat; bei Gleichstand das ältere Ergebnis.
  /// WHY feste Regel: sonst bestätigt jede Seite einen anderen Versuch → verschiedene Schlüssel.
  /// `false` = ein vorrangiges Ergebnis war schon da.
  bool _place(PairCandidate candidate) {
    final int at = _candidates.indexWhere((PairCandidate c) => c.peer.id == candidate.peer.id);
    if (at >= 0 && _initiator(candidate).compareTo(_initiator(_candidates[at])) >= 0) {
      return false;
    }
    if (at >= 0) {
      _candidates[at] = candidate;
    } else {
      _candidates.add(candidate);
    }
    _changes.add(null);
    return true;
  }

  String _initiator(PairCandidate c) => switch (c.role) {
    PairRole.initiator => identity.deviceId,
    PairRole.responder => c.peer.id,
  };

  // --- Seite R: Anfragen am Port ---

  /// Antwort auf einen Schritt.  Der Aufrufer prüft vorher, dass die Anfrage aus dem WLAN kommt.
  Future<PairAnswer> answer(PairStep step, Uint8List body, String address) async {
    if (!isOpen) {
      return const PairRefused();
    }
    try {
      return switch (step) {
        PairStep.hello =>
          body.isEmpty
              ? PairReply(PairHelloReply(id: identity.deviceId, name: identity.name).encode())
              : const PairRejected(),
        PairStep.commit => await _commit(PairCommit.decode(body), address),
        PairStep.reveal => await _reveal(PairReveal.decode(body), address),
      };
    } on FormatException catch (e) {
      Log.d(_tag, 'Kopplung $step: $e');
      return const PairRejected();
    } on CodecException catch (e) {
      Log.d(_tag, 'Kopplung $step: ${e.message}');
      return const PairRejected();
    }
  }

  /// Offene Versuche, laufende `reveal` und Ergebnisse zusammen an der Grenze?
  bool get _full {
    final DateTime now = clock();
    _attempts.removeWhere(
      (String _, _Attempt a) => now.difference(a.at) > config.pairAttemptTimeout,
    );
    return _attempts.length + _revealing + _candidates.length >= config.pairMaxPending;
  }

  /// WHY je Adresse einer: ein einzelnes Gerät im WLAN belegte sonst alle Plätze.
  bool _busy(String address) => _attempts.values.any((_Attempt a) => a.address == address);

  Future<PairAnswer> _commit(PairCommit commit, String address) async {
    if (_full || _busy(address)) {
      return const PairRefused();
    }
    final int generation = _generation;
    final EphemeralKey eph = await EphemeralKey.generate();
    if (generation != _generation || !isOpen || _full || _busy(address)) {
      return const PairRefused();
    }
    final String token = randomId();
    _attempts[token] = _Attempt(eph, commit.commitment, address, clock());
    return PairReply(PairCommitReply(attempt: token, ephR: eph.publicKey).encode());
  }

  Future<PairAnswer> _reveal(PairReveal reveal, String address) async {
    // WHY sofort entfernen: jeder Versuch gilt genau einmal, auch wenn er scheitert.
    final _Attempt? attempt = _attempts.remove(reveal.attempt);
    if (attempt == null ||
        attempt.address != address ||
        clock().difference(attempt.at) > config.pairAttemptTimeout ||
        !constantTimeEquals(pairCommitment(reveal.ephI), attempt.commitment)) {
      return const PairRejected();
    }
    final int generation = _generation;
    _revealing++;
    try {
      final Uint8List th = pairTranscript(reveal.ephI, attempt.eph.publicKey);
      final Uint8List master = await pairMaster(attempt.eph, reveal.ephI, th);
      final TrustedDevice peer = await openPairCard(
        sealed: reveal.card,
        master: master,
        th: th,
        role: PairRole.initiator,
      );
      final Uint8List card = await sealPairCard(
        identity: identity,
        master: master,
        th: th,
        role: PairRole.responder,
      );
      final bool taken = await isTaken(peer.id);
      if (taken || generation != _generation || !isOpen) {
        return const PairRefused();
      }
      final bool placed = _place(
        PairCandidate(
          attempt: reveal.attempt,
          role: PairRole.responder,
          peer: peer,
          master: master,
          transcript: th,
        ),
      );
      return placed ? PairReply(PairRevealReply(card).encode()) : const PairRefused();
    } finally {
      _revealing--;
    }
  }
}
