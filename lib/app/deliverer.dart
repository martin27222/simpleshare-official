// WHAT: Führt aus, was `deliveryFor` entschieden hat: speichern, kopieren, Hinweis zeigen – und gibt danach die lokale Kopie frei (PLAN §5 „Empfangen", D11, D12, D29, D30).
// WHY: eigene Klasse: derselbe Ablauf gilt für frisch empfangene Elemente und für solche, die beim letzten Mal nicht gespeichert werden konnten (z. B. App beendet).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:simpleshare/app/delivery.dart';
import 'package:simpleshare/app/platform_port.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/errors/error_log.dart';
import 'package:simpleshare/core/friends/friend_book.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/store/models.dart';

const String _tag = 'deliver';

class Deliverer {
  Deliverer({
    required this.store,
    required this.port,
    required this.consume,
    required this.settings,
    required this.notify,
    required this.cancel,
    required this.platform,
    required this.friends,
    this.clock = systemClock,
  });

  final LocalStore store;
  final PlatformPort port;

  /// Lokale Kopie freigeben (`SyncEngine.consume`).
  final Future<void> Function(String itemId) consume;

  /// Aktuelle Einstellungen; je Element einmal gelesen.
  final Future<AppSettings> Function() settings;
  final void Function(Notice notice) notify;
  final void Function(String key) cancel;
  final DevicePlatform platform;

  /// Freunde: Name und „Immer annehmen“ (Plan F_freunde E10).
  final FriendBook friends;
  final Clock clock;

  /// Elemente in Arbeit; der Completer meldet das Ende (für „Annehmen“/„Ablehnen“, die warten).
  final Map<String, Completer<void>> _busy = <String, Completer<void>>{};
  final Set<String> _copyOffered = <String>{};
  final Set<String> _placeAsked = <String>{};
  final Set<String> _failed = <String>{};

  /// Vom Nutzer angenommen, mit Zeitpunkt (Frist fürs „Kopieren“ ab dann).  WHY nur im Speicher:
  /// nach einem Neustart erneut zu fragen schadet nicht, ein gespeicherter Zustand mehr schon.
  final Map<String, DateTime> _acceptedAt = <String, DateTime>{};
  final Set<String> _acceptAsked = <String>{};
  final Map<String, int> _counts = <String, int>{};

  bool _claim(String id) {
    if (_busy.containsKey(id)) {
      return false;
    }
    _busy[id] = Completer<void>();
    return true;
  }

  void _release(String id) => _busy.remove(id)?.complete();

  /// Wartet, bis niemand mehr an [id] arbeitet, und übernimmt es dann.
  Future<void> _claimWhenFree(String id) async {
    while (!_claim(id)) {
      await _busy[id]?.future;
    }
  }

  /// Lokale Kopie freigeben und den Zustand dieses Elements vergessen.
  Future<void> _consume(String id) async {
    await consume(id);
    _acceptedAt.remove(id);
    _acceptAsked.remove(id);
  }

  /// Eingänge, die auf „Annehmen“ warten.  WHY berechnet statt gemerkt: stimmt auch vor dem
  /// ersten `resume` nach einem Neustart und nach „Immer annehmen“.
  Future<Set<String>> awaitingAcceptance() async => <String>{
    for (final InboxEntry e in await store.inbox())
      if (e.status == InboxStatus.acked && await _mustAsk(e)) e.itemId,
  };

  /// Entscheidung für [e] mit allem, was nur der Deliverer weiß.
  Future<Delivery> _deliveryOf(InboxEntry e, AppSettings current) async => deliveryFor(
    e.manifest,
    current,
    autoCopy: await _fromGroup(e) || _acceptedAt.containsKey(e.itemId),
  );

  /// Von einem eigenen Gerät?  WHY `friendId` zuerst: was ein Freund geschickt hat, gilt nie als
  /// eigenes Gerät, auch wenn es eine solche ID trägt.
  Future<bool> _fromGroup(InboxEntry e) async =>
      e.friendId == null &&
      ((await store.trust())?.devices.containsKey(e.manifest.sender) ?? false);

  int _count(String key) => _counts[key] = (_counts[key] ?? 0) + 1;

  Future<String> _senderName(InboxEntry e) async => switch (e.friendId) {
    null => (await store.trust())?.devices[e.manifest.sender]?.name ?? '',
    _ => (await _friend(e))?.labelOf(e.manifest.sender) ?? '',
  };

  /// Freundschaft, über die [e] kam (beim Annehmen festgehalten); `null` = keine oder entfernt.
  /// WHY nicht über die Geräte-ID: ein Gerät kann zu zwei Freundschaften gehören (Fund 5).
  /// WHY Fehler schlucken (ins Protokoll): eine unlesbare Freundesliste darf das Speichern von
  /// Elementen eigener Geräte nicht verhindern; für Freunde gilt dann „fragen“.
  Future<Friend?> _friend(InboxEntry e) async {
    final String? id = e.friendId;
    if (id == null) {
      return null;
    }
    try {
      return await friends.byId(id);
    } on FormatException catch (error, stack) {
      ErrorLog.record(error, stack, flow: 'freunde');
      return null;
    }
  }

  Future<bool> _mustAsk(InboxEntry e) async => needsAcceptance(
    fromGroup: await _fromGroup(e),
    alwaysAccept: (await _friend(e))?.alwaysAccept ?? false,
    accepted: _acceptedAt.containsKey(e.itemId),
  );

  /// Element liegt bereit, wird aber nicht von selbst geladen (PLAN D11).
  Future<void> offered(InboxEntry entry) async {
    final Manifest m = entry.manifest;
    final String key = noticeKey(m);
    notify(
      DownloadOffered(
        key,
        sender: await _senderName(entry),
        kind: m.kind,
        count: _count('offer/$key'),
      ),
    );
  }

  /// Angebot oder halb geladenes Element ist verfallen → Hinweis zurücknehmen.
  void dropped(InboxEntry entry) => cancel(noticeKey(entry.manifest));

  /// Alle bestätigten Eingänge abarbeiten: frische, liegen gebliebene und verfallene Angebote.
  Future<void> resume() async {
    for (final InboxEntry entry in await store.inbox()) {
      if (entry.status == InboxStatus.acked) {
        await deliver(entry);
      }
    }
  }

  /// [entry] ist vollständig, geprüft und bestätigt.
  Future<void> deliver(InboxEntry entry) async {
    final Manifest m = entry.manifest;
    final String id = m.itemId;
    if (!_claim(id)) {
      return; // Läuft schon (Ereignis und `resume` können sich überschneiden).
    }
    try {
      final String sender = await _senderName(entry);
      final String key = noticeKey(m);
      if (await _mustAsk(entry)) {
        if (acceptWaitExpired(entry, clock())) {
          await _consume(id);
          cancel(key);
        } else if (_acceptAsked.add(id)) {
          notify(FriendItemWaiting(key, itemId: id, sender: sender, kind: m.kind, size: m.size));
        }
        return;
      }
      switch (await _deliveryOf(entry, await settings())) {
        case CopyText():
          await _copy(m);
          await _consume(id);
          notify(TextCopied(key, sender: sender));
        case OfferCopy():
          if (copyOfferExpired(_acceptedAt[id] ?? entry.receivedAt, clock())) {
            await _consume(id);
            cancel(key);
          } else if (_copyOffered.add(id)) {
            notify(CopyOffered(key, itemId: id, sender: sender, kind: m.kind));
          }
        case AskPlace():
          if (_placeAsked.add(id)) {
            notify(
              PlaceRequested(
                key,
                itemId: id,
                sender: sender,
                kind: m.kind,
                count: _count('ask/$key'),
              ),
            );
          }
        case SaveAs(:final SaveTarget target, :final String name):
          await _save(m, name, target, sender);
      }
    } on Exception catch (e, stack) {
      // Element bleibt im Eingang → nächster `resume` versucht es erneut.
      Log.d(_tag, 'Zustellen von $id gescheitert: $e');
      // WHY nur beim ersten Mal ins Protokoll: wie die Meldung; jeder Abruf versucht es erneut.
      if (_failed.add(id)) {
        ErrorLog.record(e, stack, flow: 'speichern');
        notify(SaveFailed(noticeKey(m), sender: await _senderName(entry)));
      }
    } finally {
      _release(id);
    }
  }

  Future<void> _save(Manifest m, String name, SaveTarget target, String sender) async {
    final String key = noticeKey(m);
    await port.saveFile(store.inboxDataFile(m.itemId), name: name, mime: m.mime, target: target);
    await _consume(m.itemId);
    notify(ItemsSaved(key, sender: sender, kind: m.kind, count: _count('saved/$key')));
  }

  /// „Annehmen“: wie jedes andere Element weiter zustellen.  Tut nichts, wenn [itemId] nicht
  /// (mehr) wartet.  WHY erst merken, dann warten: ein laufendes `deliver` hat vielleicht schon
  /// „fragen“ entschieden; danach stellt dieser Aufruf zu, jedes spätere sieht die Zusage.
  Future<void> accept(String itemId) async {
    final InboxEntry? entry = await store.inboxEntry(itemId);
    if (entry == null || entry.status != InboxStatus.acked) {
      return;
    }
    _acceptedAt[itemId] = clock();
    cancel(noticeKey(entry.manifest));
    await _busy[itemId]?.future;
    final InboxEntry? still = await store.inboxEntry(itemId);
    if (still != null && still.status == InboxStatus.acked) {
      await deliver(still);
    }
  }

  /// „Ablehnen“: Daten löschen (E10).  Der Freund erfährt nichts; er hat die Bestätigung schon.
  /// WHY warten statt überspringen: ein gleichzeitiger `resume` darf das Ablehnen nicht schlucken.
  Future<void> decline(String itemId) async {
    await _claimWhenFree(itemId);
    try {
      final InboxEntry? entry = await store.inboxEntry(itemId);
      if (entry == null || entry.status != InboxStatus.acked || !await _mustAsk(entry)) {
        return;
      }
      await _consume(itemId);
      cancel(noticeKey(entry.manifest));
    } finally {
      _release(itemId);
    }
  }

  /// Elemente, die gerade auf die Wahl des Speicherorts warten.
  Future<List<InboxEntry>> waitingForPlace() async {
    final AppSettings current = await settings();
    return <InboxEntry>[
      for (final InboxEntry entry in await store.inbox())
        if (entry.status == InboxStatus.acked &&
            await _deliveryOf(entry, current) is AskPlace &&
            !await _mustAsk(entry))
          entry,
    ];
  }

  /// Nutzer hat für [itemId] einen Ort gewählt.  Gilt für alle wartenden Elemente desselben
  /// Stapels und derselben Art (Bild/Video bzw. Datei).  WHY: eine Frage je Stapel, nicht je Datei.
  /// Tut nichts, wenn [itemId] nicht (mehr) wartet.
  Future<void> saveChosen(String itemId, SaveTarget target) async {
    final List<InboxEntry> waiting = await waitingForPlace();
    final Manifest? chosen = waiting
        .map((InboxEntry e) => e.manifest)
        .where((Manifest m) => m.itemId == itemId)
        .firstOrNull;
    if (chosen == null) {
      return;
    }
    if (target is SaveToGallery && !(isMedia(chosen) && hasGallery(platform))) {
      throw ArgumentError('Galerie nur für Bilder und Videos, nur wo es eine gibt');
    }
    final AppSettings current = await settings();
    for (final InboxEntry entry in waiting) {
      final Manifest m = entry.manifest;
      final bool sameBatch = noticeKey(m) == noticeKey(chosen) && isMedia(m) == isMedia(chosen);
      if (!sameBatch || !_claim(m.itemId)) {
        continue;
      }
      try {
        final String name = switch (await _deliveryOf(entry, current)) {
          AskPlace(:final String name) => name,
          CopyText() || OfferCopy() || SaveAs() => throw StateError('wartet nicht auf Ort'),
        };
        await _save(m, name, target, await _senderName(entry));
        _placeAsked.remove(m.itemId);
      } finally {
        _release(m.itemId);
      }
    }
  }

  /// Nutzer hat „Kopieren" getippt.  Tut nichts, wenn das Angebot schon weg ist.
  Future<void> copyNow(String itemId) async {
    final InboxEntry? entry = await store.inboxEntry(itemId);
    // WHY auch hier: ein Tipp auf einen alten Hinweis darf die Frage „Annehmen“ nicht umgehen.
    if (entry == null ||
        entry.status != InboxStatus.acked ||
        await _mustAsk(entry) ||
        !_claim(itemId)) {
      return;
    }
    try {
      await _copy(entry.manifest);
      await _consume(itemId);
      cancel(noticeKey(entry.manifest));
    } finally {
      _release(itemId);
    }
  }

  /// In die Zwischenablage legen und das Leeren ansetzen (PLAN D29).
  Future<void> _copy(Manifest m) async {
    final File data = store.inboxDataFile(m.itemId);
    if (m.kind == ItemKind.image) {
      await port.setClipboardImage(data, mime: m.mime);
    } else {
      await port.setClipboardText(utf8.decode(await data.readAsBytes()));
    }
    await port.scheduleClipboardClear(config.clipboardClearAfter);
  }
}
