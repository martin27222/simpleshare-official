// WHAT: Vertrauensregeln (PLAN D3): wer wird übernommen, wer muss gefragt werden, wer wird ignoriert.
// WHY: an dieser Regel hängt, ob sich ein Gerät als ein anderes ausgeben kann.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/crypto/signing.dart';
import 'package:simpleshare/core/group/trust.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';

class Dev {
  Dev(this.name, this.id, this.keys);

  final String name;
  final String id;
  final DeviceKeyPair keys;

  static Future<Dev> make(String name) async =>
      Dev(name, randomId(), await DeviceKeyPair.generate());

  DeviceRecord record() => DeviceRecord(
    id: id,
    name: name,
    platform: DevicePlatform.linux,
    publicKey: keys.publicKey,
    createdAt: DateTime.utc(2026),
    approvedBy: null,
    approvalSig: null,
  );

  /// Dieses Gerät lässt [other] zu.
  Future<DeviceRecord> approve(DeviceRecord other) async => other.withApproval(
    approvedBy: id,
    approvalSig: await keys.sign(approvalMessage(other.id, other.publicKey)),
  );
}

List<String> ids(List<DeviceRecord> records) => records.map((DeviceRecord r) => r.id).toList();

void main() {
  late Dev mac;
  late Dev phone;
  late Dev tablet;
  late Dev evil;

  setUp(() async {
    mac = await Dev.make('Mac');
    phone = await Dev.make('Handy');
    tablet = await Dev.make('Tablet');
    evil = await Dev.make('Fremd');
  });

  Future<TrustEvaluation> evaluate(
    List<DeviceRecord> records, {
    List<Dev>? trusted,
    Set<String> blocked = const <String>{},
  }) => evaluateTrust(
    selfId: mac.id,
    trustedKeys: <String, Uint8List>{
      for (final Dev d in trusted ?? <Dev>[mac]) d.id: d.keys.publicKey,
    },
    blocked: blocked,
    records: records,
  );

  group('Laufender Betrieb', () {
    test('unbestätigtes Gerät → wartet auf den Nutzer', () async {
      final TrustEvaluation e = await evaluate(<DeviceRecord>[phone.record()]);
      expect(e.adopt, isEmpty);
      expect(ids(e.pending), <String>[phone.id]);
    });

    test('von vertrautem Gerät zugelassen → übernommen, ohne Frage', () async {
      final TrustEvaluation e = await evaluate(
        <DeviceRecord>[await phone.approve(tablet.record())],
        trusted: <Dev>[mac, phone],
      );
      expect(ids(e.adopt), <String>[tablet.id]);
      expect(e.pending, isEmpty);
    });

    test('Kette: Mac kennt Handy; Handy ließ Tablet zu; Tablet ließ Fremd zu', () async {
      final Dev fourth = await Dev.make('Viertes');
      final TrustEvaluation e = await evaluate(
        <DeviceRecord>[
          // absichtlich in „falscher" Reihenfolge
          await tablet.approve(fourth.record()),
          await phone.approve(tablet.record()),
        ],
        trusted: <Dev>[mac, phone],
      );
      expect(ids(e.adopt).toSet(), <String>{tablet.id, fourth.id});
    });

    test('Zulassung durch unbekanntes Gerät zählt nicht', () async {
      final TrustEvaluation e = await evaluate(<DeviceRecord>[await evil.approve(tablet.record())]);
      expect(e.adopt, isEmpty);
      expect(ids(e.pending), <String>[tablet.id]);
    });

    test('gefälschte Zulassung (Signatur passt nicht zum Eintrag) zählt nicht', () async {
      // Signatur wurde für das Tablet ausgestellt, hängt aber am Eintrag von „Fremd".
      final DeviceRecord forSomeoneElse = await mac.approve(tablet.record());
      final DeviceRecord forged = evil.record().withApproval(
        approvedBy: mac.id,
        approvalSig: forSomeoneElse.approvalSig!,
      );
      final TrustEvaluation e = await evaluate(<DeviceRecord>[forged]);
      expect(e.adopt, isEmpty);
      expect(ids(e.pending), <String>[evil.id]);
    });

    test('sich selbst zulassen reicht im Betrieb nicht', () async {
      final TrustEvaluation e = await evaluate(<DeviceRecord>[await evil.approve(evil.record())]);
      expect(e.adopt, isEmpty);
      expect(ids(e.pending), <String>[evil.id]);
    });

    test('bekannte ID mit anderem Schlüssel → Konflikt, nie übernommen', () async {
      final DeviceRecord impostor = DeviceRecord(
        id: phone.id,
        name: 'Handy',
        platform: DevicePlatform.android,
        publicKey: evil.keys.publicKey,
        createdAt: DateTime.utc(2026),
        approvedBy: null,
        approvalSig: null,
      );
      final TrustEvaluation e = await evaluate(
        <DeviceRecord>[await evil.approve(impostor)],
        trusted: <Dev>[mac, phone, evil],
      );
      expect(ids(e.conflicts), <String>[phone.id]);
      expect(e.adopt, isEmpty);
      expect(e.pending, isEmpty);
    });

    test('gesperrtes Gerät: weder übernommen noch erneut gefragt', () async {
      final TrustEvaluation e = await evaluate(
        <DeviceRecord>[await phone.approve(tablet.record())],
        trusted: <Dev>[mac, phone],
        blocked: <String>{tablet.id},
      );
      expect(e.adopt, isEmpty);
      expect(e.pending, isEmpty);
    });

    test('eigener Eintrag: zugelassen ja/nein', () async {
      expect((await evaluate(<DeviceRecord>[mac.record()])).selfApproved, isFalse);
      expect(
        (await evaluate(
          <DeviceRecord>[await phone.approve(mac.record())],
          trusted: <Dev>[mac, phone],
        )).selfApproved,
        isTrue,
      );
      expect(
        (await evaluate(<DeviceRecord>[await evil.approve(mac.record())])).selfApproved,
        isFalse,
      );
      expect((await evaluate(<DeviceRecord>[])).selfApproved, isFalse);
    });
  });

  group('Beitritt', () {
    test('erstes Gerät (selbst zugelassen) und alles, was daran hängt, wird gezeigt', () async {
      final JoinEvaluation e = await evaluateJoinList(<DeviceRecord>[
        await phone.approve(tablet.record()),
        await mac.approve(phone.record()),
        await mac.approve(mac.record()),
        evil.record(),
      ]);
      expect(ids(e.trusted).toSet(), <String>{mac.id, phone.id, tablet.id});
      expect(ids(e.pending), <String>[evil.id]);
    });

    test('selbst zugelassen mit falscher Signatur ist kein Anker', () async {
      final DeviceRecord broken = mac.record().withApproval(
        approvedBy: mac.id,
        approvalSig: Uint8List(64),
      );
      final JoinEvaluation e = await evaluateJoinList(<DeviceRecord>[
        broken,
        await mac.approve(phone.record()),
      ]);
      expect(e.trusted, isEmpty);
      expect(e.pending.length, 2);
    });

    test('leere Liste', () async {
      final JoinEvaluation e = await evaluateJoinList(<DeviceRecord>[]);
      expect(e.trusted, isEmpty);
      expect(e.pending, isEmpty);
    });
  });
}
