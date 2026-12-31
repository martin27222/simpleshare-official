// WHAT: „Annehmen“ vor dem Speichern bei Elementen von Freunden (Plan F_freunde E10): Deliverer mit echtem Empfang über den Direktweg zwischen zwei Welten.

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/app/deliverer.dart';
import 'package:simpleshare/app/delivery.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/enqueue.dart';

import '../support/fake_port.dart';
import '../support/world.dart';

void main() {
  late TestWorld home;
  late TestWorld away;
  late TestDevice phone;
  late TestDevice friend;
  late FakePort port;
  late List<Notice> notices;
  late Deliverer deliverer;
  late AppSettings settings;

  Deliverer make() => Deliverer(
    store: phone.store,
    port: port,
    consume: phone.engine.consume,
    settings: () async => settings,
    notify: notices.add,
    cancel: (_) {},
    platform: DevicePlatform.linux,
    friends: phone.friends,
    clock: home.clock,
  );

  setUp(() async {
    home = await TestWorld.start(now: DateTime.now().toUtc());
    away = await TestWorld.local();
    phone = await home.addDevice('Handy', direct: true);
    friend = await away.addDevice('Freund', direct: true);
    await befriend(phone, friend);
    await friend.learn(phone);
    for (int i = 0; i < 2; i++) {
      await home.settleDiscovery();
      await away.settleDiscovery();
    }
    port = FakePort();
    notices = <Notice>[];
    settings = AppSettings.defaults(DevicePlatform.linux);
    deliverer = make();
  });

  Future<InboxEntry> textFromFriend() async {
    final String id = await enqueueText(
      friend.store,
      'hallo',
      target: SendToFriend(phone.id),
      clock: away.clock,
    );
    await friend.sync();
    return (await phone.store.inboxEntry(id))!;
  }

  test('needsAcceptance: nur Fremde ohne „Immer annehmen“ und ohne Zusage', () {
    expect(needsAcceptance(fromGroup: false, alwaysAccept: false, accepted: false), isTrue);
    expect(needsAcceptance(fromGroup: true, alwaysAccept: false, accepted: false), isFalse);
    expect(needsAcceptance(fromGroup: false, alwaysAccept: true, accepted: false), isFalse);
    expect(needsAcceptance(fromGroup: false, alwaysAccept: false, accepted: true), isFalse);
  });

  test('vom Freund: erst fragen, nach „Annehmen“ in die Zwischenablage', () async {
    final InboxEntry entry = await textFromFriend();
    await deliverer.deliver(entry);
    await deliverer.deliver(entry); // zweites Ereignis fragt nicht noch einmal
    expect(notices.whereType<FriendItemWaiting>(), hasLength(1));
    expect(port.clipboardText, isNull);
    expect(await deliverer.awaitingAcceptance(), contains(entry.itemId));
    expect(await deliverer.waitingForPlace(), isEmpty);
    await deliverer.copyNow(entry.itemId); // alter Hinweis umgeht die Frage nicht
    expect(port.clipboardText, isNull);
    // Neustart: ein neuer Deliverer kennt die Frage auch ohne `deliver`.
    expect(await make().awaitingAcceptance(), contains(entry.itemId));

    await deliverer.accept(entry.itemId);
    expect(port.clipboardText, 'hallo');
    expect(await deliverer.awaitingAcceptance(), isEmpty);
    expect(await phone.store.inboxEntry(entry.itemId), isNull);
  });

  test('Annehmen nach 10 min: „Kopieren“-Frist zählt erst ab dem Annehmen', () async {
    settings = settings.copyWith(copyTextAutomatically: false);
    final InboxEntry entry = await textFromFriend();
    await deliverer.deliver(entry);
    home.advance(const Duration(minutes: 10));
    await deliverer.accept(entry.itemId);
    expect(notices.whereType<CopyOffered>(), hasLength(1));
    expect(await phone.store.inboxEntry(entry.itemId), isNotNull);
    await deliverer.copyNow(entry.itemId);
    expect(port.clipboardText, 'hallo');
  });

  test('unbeantwortet: nach einem Tag gelöscht', () async {
    final InboxEntry entry = await textFromFriend();
    await deliverer.deliver(entry);
    home.advance(config.friendAcceptWait);
    await deliverer.resume();
    expect(await phone.store.inboxEntry(entry.itemId), isNull);
    expect(port.clipboardText, isNull);
  });

  test('„Ablehnen“ während eines laufenden Zustellens geht nicht verloren', () async {
    final InboxEntry entry = await textFromFriend();
    final Future<void> running = deliverer.deliver(entry);
    await deliverer.decline(entry.itemId);
    await running;
    expect(await phone.store.inboxEntry(entry.itemId), isNull);
    expect(port.clipboardText, isNull);
  });

  test('„Ablehnen“ löscht die Daten, ohne zu speichern', () async {
    final InboxEntry entry = await textFromFriend();
    await deliverer.deliver(entry);
    await deliverer.decline(entry.itemId);
    expect(port.clipboardText, isNull);
    expect(await deliverer.awaitingAcceptance(), isEmpty);
    expect(await phone.store.inboxEntry(entry.itemId), isNull);
  });

  test('„Immer annehmen“: ohne Frage, Text aber nur als „Kopieren“-Angebot', () async {
    await phone.friends.setAlwaysAccept(friend.id, true);
    final InboxEntry entry = await textFromFriend();
    await deliverer.deliver(entry);
    expect(notices.whereType<FriendItemWaiting>(), isEmpty);
    expect(notices.whereType<CopyOffered>(), hasLength(1));
    expect(port.clipboardText, isNull);
  });
}
