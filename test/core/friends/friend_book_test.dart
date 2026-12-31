// WHAT: Freundesliste im sicheren Speicher (PLAN D45): speichern, ersetzen, umbenennen, entfernen, Grenze.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';

import '../../support/harness.dart';

Friend _friend(String id, {String name = 'Ben'}) => Friend(
  device: TrustedDevice(
    id: id,
    name: name,
    platform: DevicePlatform.android,
    publicKey: randomBytes(32),
  ),
  master: randomBytes(32),
  addedAt: DateTime.utc(2026, 12, 26),
  alwaysAccept: false,
  pairedBy: randomId(),
  devices: const <TrustedDevice>[],
  devicesAt: null,
);

void main() {
  test('überlebt einen Neustart; erneutes Koppeln ersetzt den Eintrag', () async {
    final MemorySecretStore secrets = MemorySecretStore();
    final String id = randomId();
    await FriendBook(secrets).add(_friend(id));
    final Friend again = _friend(id, name: 'Ben neu');
    final FriendBook book = FriendBook(secrets);
    await book.add(again);

    final List<Friend> loaded = await FriendBook(secrets).all();
    expect(loaded.single.device.name, 'Ben neu');
    expect(loaded.single.master, again.master);
  });

  test('umbenennen, „Immer annehmen“ und entfernen', () async {
    final MemorySecretStore secrets = MemorySecretStore();
    final FriendBook book = FriendBook(secrets);
    final Friend ben = _friend(randomId());
    final Friend cem = _friend(randomId(), name: 'Cem');
    await book.add(ben);
    await book.add(cem);
    await book.setAlwaysAccept(ben.id, true);
    await book.rename(ben.id, 'Benni');
    await book.remove(cem.id);

    final List<Friend> loaded = await FriendBook(secrets).all();
    expect(loaded.map((Friend f) => f.device.name), <String>['Benni']);
    expect(loaded.single.master, ben.master);
    expect(loaded.single.alwaysAccept, isTrue);
    await expectLater(book.rename(ben.id, ''), throwsFormatException);
  });

  test('höchstens maxFriends; ein Fehler blockiert spätere Änderungen nicht', () async {
    final FriendBook book = FriendBook(MemorySecretStore());
    for (int i = 0; i < config.maxFriends; i++) {
      await book.add(_friend(randomId()));
    }
    await expectLater(book.add(_friend(randomId())), throwsStateError);
    final Friend first = (await book.all()).first;
    await book.remove(first.id);
    await book.add(_friend(randomId()));
    expect(await book.all(), hasLength(config.maxFriends));
  });

  test('Abgleich (F4): nur neuere Revisionen; neuere vom Server schlägt offene Änderung', () async {
    final FriendBook book = FriendBook(MemorySecretStore());
    final Friend ben = _friend(randomId());
    await book.add(ben);
    expect((await book.changes()).dirty, <String>{ben.id});
    await book.markUploaded(ben, 1);
    expect((await book.changes()).dirty, isEmpty);

    // Gleiche oder ältere Revision (wieder eingespielt) → nichts.
    await book.applyShared(ben.renamed('Alt'), 1);
    expect((await book.byId(ben.id))!.device.name, 'Ben');

    // Hochgeladen wurde ein älterer Stand → bleibt offen.
    await book.rename(ben.id, 'Neu');
    await book.markUploaded(ben, 2);
    expect((await book.changes()).dirty, <String>{ben.id});

    // Anderes Gerät war schneller (Rev 3) → dessen Stand, darauf der offene Name; bleibt offen.
    await book.applyShared(ben.renamed('Server').withAlwaysAccept(true), 3);
    expect((await book.byId(ben.id))!.device.name, 'Neu');
    expect((await book.byId(ben.id))!.alwaysAccept, isTrue);
    expect((await book.changes()).dirty, <String>{ben.id});

    // Lösch-Eintrag derselben Freundschaft gewinnt auch mit älterer Revision; der Freund kommt
    // nicht zurück, und ein neuerer Eintrag auf dem Server lässt den Lösch-Eintrag neu hochgehen.
    await book.applyRemoved(ben.id, 2, ben.stamp);
    expect(await book.byId(ben.id), isNull);
    await book.applyShared(ben.renamed('Zurück'), 9);
    expect(await book.byId(ben.id), isNull);
    expect((await book.changes()).removed, <String>{ben.id});
    await book.markDeleted(ben.id, 10);
    expect((await book.changes()).removed, isEmpty);
    expect((await book.changes()).revs[ben.id], 10);
  });

  test('Lösch-Eintrag einer alten Kopplung trifft eine neue Kopplung nicht', () async {
    final FriendBook book = FriendBook(MemorySecretStore());
    final Friend old = _friend(randomId());
    await book.add(old);
    await book.remove(old.id);
    final Friend again = Friend.fromJson(<String, Object?>{
      ...old.toJson(),
      'master': b64Encode(randomBytes(32)),
      'addedAt': old.addedAt.add(const Duration(seconds: 1)).millisecondsSinceEpoch,
    });
    await book.add(again);
    await book.markUploaded(again, 3);
    await book.applyRemoved(old.id, 2, old.stamp);
    expect(await book.byId(old.id), isNotNull);
    // Kommt der alte Lösch-Eintrag mit höherer Revision, geht die neue Kopplung erneut hoch.
    await book.applyRemoved(old.id, 5, old.stamp);
    expect(await book.byId(old.id), isNotNull);
    expect((await book.changes()).dirty, <String>{old.id});
  });

  test('offene Änderung wird auf einen neueren Stand vom Server angewendet (Fund 1)', () async {
    final FriendBook book = FriendBook(MemorySecretStore());
    final Friend ben = _friend(randomId()).withAlwaysAccept(true);
    await book.add(ben);
    await book.markUploaded(ben, 1);
    await book.setAlwaysAccept(ben.id, false);
    await book.applyShared(ben.renamed('Benni'), 2);
    final Friend now = (await book.byId(ben.id))!;
    expect(now.device.name, 'Benni');
    expect(now.alwaysAccept, isFalse);
    expect((await book.changes()).dirty, <String>{ben.id});
    await book.markUploaded(now, 3);
    expect((await book.changes()).dirty, isEmpty);
    // Danach gilt wieder der Server.
    await book.applyShared(now.withAlwaysAccept(true), 4);
    expect((await book.byId(ben.id))!.alwaysAccept, isTrue);
  });

  test('gleiche Geräteliste erneut gemeldet → nicht hochladen (Fund 2)', () async {
    final FriendBook book = FriendBook(MemorySecretStore());
    final Friend ben = _friend(randomId());
    await book.add(ben);
    await book.markUploaded(ben, 1);
    expect(
      await book.setDevices(
        ben.id,
        const <TrustedDevice>[],
        DateTime.utc(2027),
        excluded: <String>{},
      ),
      isTrue,
    );
    expect((await book.changes()).dirty, isEmpty);
  });

  test(
    'Geräteliste: nur neuere, ohne eigene Geräte-IDs; Gerät eines anderen Freundes darf stehen',
    () async {
      final FriendBook book = FriendBook(MemorySecretStore());
      final Friend ben = _friend(randomId());
      final Friend cem = _friend(randomId(), name: 'Cem');
      await book.add(ben);
      await book.add(cem);
      TrustedDevice device(String name) => TrustedDevice(
        id: randomId(),
        name: name,
        platform: DevicePlatform.linux,
        publicKey: randomBytes(32),
      );
      final TrustedDevice laptop = device('Laptop');
      final TrustedDevice mine = device('Meins');
      final DateTime at = DateTime.utc(2026, 12, 27);
      expect(
        await book.setDevices(
          ben.id,
          <TrustedDevice>[laptop, mine, cem.device],
          at,
          excluded: <String>{mine.id},
        ),
        isTrue,
      );
      final Friend found = (await book.byId(ben.id))!;
      // WHY Cem darf stehen: über Kreuz gekoppelt gehört ein Gerät zu zwei Freundschaften (Fund 5).
      expect(found.devices.map((TrustedDevice d) => d.id), <String>[laptop.id, cem.id]);
      expect(found.labelOf(laptop.id), 'Ben (Laptop)', reason: 'Freund voran (Fund 6)');
      expect(found.labelOf(ben.id), 'Ben');
      expect(found.labelOf(randomId()), isNull);
      expect((await book.byId(cem.id))!.labelOf(cem.id), 'Cem', reason: 'Cem bleibt Cem');
      expect(await book.setDevices(ben.id, <TrustedDevice>[], at, excluded: <String>{}), isFalse);

      // Server-Stand ohne Liste (anderes Gerät benannte um) → eigene neuere Liste bleibt, geht wieder hoch.
      await book.markUploaded((await book.byId(ben.id))!, 1);
      await book.applyShared(ben.renamed('Benni'), 2);
      final Friend merged = (await book.byId(ben.id))!;
      expect(merged.device.name, 'Benni');
      expect(merged.devices.map((TrustedDevice d) => d.id), <String>[laptop.id, cem.id]);
      expect((await book.changes()).dirty, contains(ben.id));
    },
  );

  test(
    'neue Kopplung gilt als später als der eigene Lösch-Eintrag, auch bei nachgehender Uhr',
    () async {
      final FriendBook book = FriendBook(MemorySecretStore());
      final Friend old = _friend(randomId());
      await book.add(old);
      await book.remove(old.id);
      // Uhr dieses Geräts geht 2 min nach: die neue Kopplung trägt eine frühere Zeit.
      final Friend again = Friend.fromJson(<String, Object?>{
        ...old.toJson(),
        'master': b64Encode(randomBytes(32)),
        'addedAt': old.addedAt.subtract(const Duration(minutes: 2)).millisecondsSinceEpoch,
      });
      await book.add(again);
      final Friend stored = (await book.byId(old.id))!;
      expect(stored.stamp.isNewerThan(old.stamp), isTrue);
      // Ein anderes Gerät liest den Lösch-Eintrag der alten Kopplung: die neue bleibt.
      await book.applyRemoved(old.id, 5, old.stamp);
      expect((await book.byId(old.id))?.pairTag, again.pairTag);
    },
  );
}
