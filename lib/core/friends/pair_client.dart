// WHAT: Kopplung, Seite I: Geräte mit offenem Fenster finden und mit einem davon koppeln (PROTOCOL_FREUNDE.md).  Entschieden wird hier nichts: das Ergebnis ist ein Fakt, gespeichert wird erst nach „Stimmt überein“.
// WHY: Seite I und Seite R getrennt: jede Seite hat ihren eigenen Ablauf und lässt sich allein testen.

import 'dart:typed_data';

import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/x25519.dart';
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/direct/wire.dart';
import 'package:simpleshare/core/friends/pairing.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/store/models.dart';

const String _tag = 'pair-client';

/// Ein Gerät, das gerade koppeln will, mit dem Weg dorthin.
class PairPeer {
  const PairPeer({required this.route, required this.id, required this.name});

  final DirectRoute route;
  final String id;
  final String name;
}

/// Fragt [routes] in Gruppen nach `/v1/pair/hello`.  Je Gerät der erste Weg, der antwortete.
Future<List<PairPeer>> findPairable(DirectClient client, List<DirectRoute> routes) async {
  final Map<String, PairPeer> found = <String, PairPeer>{};
  for (int start = 0; start < routes.length; start += config.scanParallelism) {
    final List<PairPeer?> batch = await Future.wait(<Future<PairPeer?>>[
      for (final DirectRoute route in routes.skip(start).take(config.scanParallelism))
        _hello(client, route),
    ]);
    for (final PairPeer peer in batch.nonNulls) {
      found.putIfAbsent(peer.id, () => peer);
    }
  }
  return found.values.toList();
}

Future<PairPeer?> _hello(DirectClient client, DirectRoute route) async {
  if (!await client.canConnect(route)) {
    return null;
  }
  final Uint8List? reply = await client.pairCall(route, PairStep.hello, Uint8List(0));
  if (reply == null) {
    return null;
  }
  try {
    final PairHelloReply hello = PairHelloReply.decode(reply);
    return PairPeer(route: route, id: hello.id, name: hello.name);
  } on FormatException catch (e) {
    Log.d(_tag, 'hello ${route.ip}: $e');
    return null;
  }
}

/// Schritte 1–5 mit [peer].  `null` = abgebrochen oder Antwort nicht echt (falsche Signatur,
/// anderes Gerät als in der Liste).
Future<PairCandidate?> pairWith({
  required DirectClient client,
  required Identity identity,
  required PairPeer peer,
}) async {
  try {
    final EphemeralKey eph = await EphemeralKey.generate();
    final Uint8List? first = await client.pairCall(
      peer.route,
      PairStep.commit,
      PairCommit(pairCommitment(eph.publicKey)).encode(),
    );
    if (first == null) {
      return null;
    }
    final PairCommitReply committed = PairCommitReply.decode(first);
    final Uint8List th = pairTranscript(eph.publicKey, committed.ephR);
    final Uint8List master = await pairMaster(eph, committed.ephR, th);
    final Uint8List? second = await client.pairCall(
      peer.route,
      PairStep.reveal,
      PairReveal(
        attempt: committed.attempt,
        ephI: eph.publicKey,
        card: await sealPairCard(
          identity: identity,
          master: master,
          th: th,
          role: PairRole.initiator,
        ),
      ).encode(),
    );
    if (second == null) {
      return null;
    }
    final TrustedDevice device = await openPairCard(
      sealed: PairRevealReply.decode(second).card,
      master: master,
      th: th,
      role: PairRole.responder,
    );
    // WHY: der Nutzer hat ein Gerät aus der Liste getippt; antwortet ein anderes, ist das ein Fehler.
    if (device.id != peer.id) {
      return null;
    }
    return PairCandidate(
      attempt: randomId(),
      role: PairRole.initiator,
      peer: device,
      master: master,
      transcript: th,
    );
  } on FormatException catch (e) {
    Log.d(_tag, 'Kopplung mit ${peer.route.ip}: $e');
    return null;
  } on CodecException catch (e) {
    Log.d(_tag, 'Kopplung mit ${peer.route.ip}: ${e.message}');
    return null;
  }
}
