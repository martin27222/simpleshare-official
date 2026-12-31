// WHAT: Freundesliste zweier eigener Geräte: jede Reihenfolge aus Entfernen, neu Koppeln, Umbenennen und Abgleich endet auf beiden Geräten gleich, und die neueste Kopplung gewinnt (Fable F3).
// WHY: alle Reihenfolgen: Einzelfälle fanden je Gegenprüfung neue Lücken derselben Art.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/friends/friend_sync.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

import '../../support/world.dart';

enum _Op { remove, repair, rename, sync }

typedef _Step = ({_Op op, int device});

const int _length = 3;

List<List<_Step>> _sequences() {
  final List<_Step> steps = <_Step>[
    for (final _Op op in _Op.values)
      for (final int device in <int>[0, 1]) (op: op, device: device),
  ];
  List<List<_Step>> grow(List<List<_Step>> from) => <List<_Step>>[
    for (final List<_Step> s in from)
      for (final _Step step in steps) <_Step>[...s, step],
  ];
  List<List<_Step>> all = <List<_Step>>[<_Step>[]];
  for (int i = 0; i < _length; i++) {
    all = grow(all);
  }
  return all;
}

void main() {
  test('jede Reihenfolge: beide Geräte gleich, neueste Kopplung gewinnt', () async {
    final List<List<_Step>> all = _sequences();
    // WHY je Welt nur einige Reihenfolgen: höchstens `config.maxFriends` Freunde, und jede weitere
    // Datei auf dem Server verlängert jeden Abgleich.
    for (int start = 0; start < all.length; start += _perWorld) {
      await _run(all.skip(start).take(_perWorld));
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}

const int _perWorld = 64;

Future<void> _run(Iterable<List<_Step>> sequences) async {
  final TestWorld world = await TestWorld.start(now: DateTime.now().toUtc());
  final List<TestDevice> devices = <TestDevice>[
    await world.addDevice('Handy'),
    await world.addDevice('Mac'),
  ];
  final List<FriendSync> syncs = <FriendSync>[
    for (final TestDevice d in devices)
      FriendSync(
        identity: d.identity,
        store: d.store,
        dav: d.dav,
        book: d.friends,
        clock: world.clock,
      ),
  ];
  Future<void> sync(int i) async {
    // WHY vorrücken: sonst liest ein Gerät ohne eigene Änderung nicht (Lese-Abstand).
    world.advance(config.friendListReadInterval);
    await syncs[i].run();
  }

  int names = 0;
  // WHY je Reihenfolge ein eigener Freund (ID): eine Welt für alle, sonst dauert der Test Minuten.
  for (final List<_Step> sequence in sequences) {
    final String id = randomId();
    final List<String> removed = <String>[];
    // WHY Uhr des Macs 2 min vor: Gewinner und Gleichstand dürfen nicht an gleichen Uhren hängen
    // (Nacharbeit 4).  Erwartet wird die Kopplung mit dem größten Stempel; dass eine spätere
    // Kopplung auf demselben Gerät gewinnt, prüft `friend_book_test`.
    Friend couple(int device) {
      world.advance(const Duration(seconds: 1));
      return Friend(
        device: TrustedDevice(
          id: id,
          name: 'Ben',
          platform: DevicePlatform.android,
          publicKey: randomBytes(32),
        ),
        master: randomBytes(32),
        addedAt: world.clock().add(Duration(minutes: 2 * device)),
        alwaysAccept: false,
        pairedBy: devices[device].id,
        devices: const <TrustedDevice>[],
        devicesAt: null,
      );
    }

    // Gespeicherte Kopplungen (nach `add`, das die Zeit ggf. anhebt); gewinnen muss die neueste.
    final List<PairStamp> created = <PairStamp>[];
    Future<void> add(int device) async {
      await devices[device].friends.add(couple(device));
      created.add((await devices[device].friends.byId(id))!.stamp);
    }

    await add(0);
    await sync(0);
    await sync(1);
    for (final _Step step in sequence) {
      final FriendBook book = devices[step.device].friends;
      final Friend? here = await book.byId(id);
      switch (step.op) {
        case _Op.remove:
          if (here != null) {
            removed.add(here.pairTag);
            await book.remove(id);
          }
        case _Op.repair:
          if (here != null) {
            removed.add(here.pairTag);
            await book.remove(id);
          }
          await add(step.device);
        case _Op.rename:
          await book.rename(id, 'Name ${names++}');
        case _Op.sync:
          await sync(step.device);
      }
    }
    for (int i = 0; i < 3; i++) {
      await sync(0);
      await sync(1);
    }
    final String label = sequence.map((_Step s) => '${s.op.name}@${s.device}').join(', ');
    final Friend? a = await devices[0].friends.byId(id);
    final Friend? b = await devices[1].friends.byId(id);
    expect(a?.toJson(), b?.toJson(), reason: 'gleich: $label');
    final PairStamp newest = created.reduce((PairStamp x, PairStamp y) => x.isNewerThan(y) ? x : y);
    final bool alive = !removed.contains(newest.pairTag);
    expect(a?.pairTag, alive ? newest.pairTag : null, reason: 'neueste Kopplung: $label');
  }
  await world.close();
}
