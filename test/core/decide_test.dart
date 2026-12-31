// WHAT: Entscheidungstabellen für `decide` und `cleanupVerdict` (PLAN P1a „decide-Tabellen").
// WHY: Tabellen: jede Zeile ist eine Regel aus PLAN/PROTOCOL; fehlt eine Zeile, fehlt ein Test.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/actions.dart';
import 'package:simpleshare/core/sync/decide.dart';
import 'package:simpleshare/core/sync/progress.dart';
import 'package:simpleshare/core/sync/snapshot.dart';

const String me = '11111111111111111111111111111111';
const String mac = '22222222222222222222222222222222';
const String tab = '33333333333333333333333333333333';
const String x = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const String y = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
const String z = 'cccccccccccccccccccccccccccccccc';

final DateTime t0 = DateTime.utc(2026, 12, 1, 12);
const int mb = 1024 * 1024;

/// Größengrenze ohne WLAN in diesen Tests (PLAN D9).
const int askLimit = 30 * mb;

const Duration wait = Duration(seconds: config.uploadWaitDefaultSeconds);

Manifest manifest({
  String id = x,
  String sender = mac,
  List<String> recipients = const <String>[me],
  bool clipboard = false,
  int? ttlSec,
  int size = 100,
  DateTime? createdAt,
}) => Manifest(
  itemId: id,
  sender: sender,
  recipients: recipients,
  createdAt: createdAt ?? t0,
  kind: clipboard ? ItemKind.text : ItemKind.file,
  clipboard: clipboard,
  ttlSec: ttlSec,
  batchId: null,
  name: 'a.bin',
  mime: 'application/octet-stream',
  size: size,
  sha256: Uint8List(32),
  chunkSize: config.chunkBytes,
  chunkCount: Manifest.chunkCountFor(size, config.chunkBytes),
  dek: Uint8List(32),
);

RemoteItem remoteItem({
  Manifest? m,
  String? id,
  ManifestStatus status = ManifestStatus.valid,
  Map<String, DateTime?> acks = const <String, DateTime?>{},
  Map<int, int> chunks = const <int, int>{0: 128},
  DateTime? modified,
  DateTime? fetchedAt,
  DateTime? folderModified,
  String? claimedSender,
}) {
  final Manifest? effective = status == ManifestStatus.valid ? (m ?? manifest(id: id ?? x)) : null;
  return RemoteItem(
    itemId: effective?.itemId ?? id ?? x,
    fetchedAt: fetchedAt ?? t0,
    folderModified: folderModified,
    status: status,
    manifest: effective,
    claimedSender: claimedSender,
    manifestModified: status == ManifestStatus.missing ? null : (modified ?? t0),
    lastActivity: modified ?? t0,
    acks: acks,
    chunks: chunks,
  );
}

OutboxEntry outboxEntry({
  String id = x,
  bool hasTarget = true,
  SendTarget target = const SendToAll(),
  bool largeApproved = false,
  Manifest? prepared,
  bool committed = false,
  Map<String, DateTime> delivered = const <String, DateTime>{},
  Set<String> declined = const <String>{},
  bool cancelled = false,
}) => OutboxEntry(
  meta: OutboxMeta(
    id: id,
    kind: ItemKind.file,
    clipboard: false,
    name: 'a.bin',
    mime: 'application/octet-stream',
    batchId: null,
    createdAt: t0,
    target: hasTarget ? target : null,
    largeApproved: largeApproved,
    cancelled: cancelled,
  ),
  state: prepared == null
      ? null
      : OutboxState(
          manifest: prepared,
          committed: committed,
          delivered: delivered,
          declined: declined,
          transfers: const <String, TransferRecord>{},
          prepareTime: null,
          wayFailures: const <WayFailure>[],
        ),
);

InboxEntry inboxEntry(
  Manifest m,
  InboxStatus status, {
  bool userRequested = false,
  DateTime? receivedAt,
  DateTime? directAt,
  String? friendId,
}) => InboxEntry(
  manifest: m,
  status: status,
  userRequested: userRequested,
  doneChunks: <int>{},
  receivedAt: receivedAt,
  directAt: directAt,
  transfer: null,
  friendId: friendId,
);

const DirectRoute lanRoute = DirectRoute(ip: '192.168.1.20', port: 47115, kind: AddressKind.lan);
const DirectRoute tailRoute = DirectRoute(ip: '100.64.0.7', port: 47115, kind: AddressKind.tailnet);

SyncSnapshot snap({
  Duration after = Duration.zero,
  List<RemoteItem> remote = const <RemoteItem>[],
  List<String> listedOnly = const <String>[],
  bool listed = true,
  bool devicesChecked = true,
  bool allFresh = true,
  List<OutboxEntry> outbox = const <OutboxEntry>[],
  List<InboxEntry> inbox = const <InboxEntry>[],
  Set<String> seen = const <String>{},
  Map<String, DateTime> received = const <String, DateTime>{},
  bool serverReachable = true,
  Map<String, List<DirectRoute>> routes = const <String, List<DirectRoute>>{},
  Set<DirectFailure> directFailed = const <DirectFailure>{},
  Set<DirectRefusal> directRefused = const <DirectRefusal>{},
  Set<String> skipped = const <String>{},
  Set<String> rejectedAcks = const <String>{},
  Set<CancelNotice> cancelNotified = const <CancelNotice>{},
  Map<DirectTarget, int> directRetries = const <DirectTarget, int>{},
  Set<DirectTarget> upgradeFailed = const <DirectTarget>{},
  Set<String> trusted = const <String>{me, mac, tab},
  Set<String> friends = const <String>{},
  bool foreground = false,
  bool metered = false,
  int webdavMax = config.webdavMaxBytesDefault,
}) => SyncSnapshot(
  localNow: t0.add(after),
  serverNow: t0.add(after),
  selfId: me,
  trustedIds: trusted,
  friendIds: friends,
  friendships: friends,
  remoteItems: listed
      ? <String, DateTime?>{
          for (final RemoteItem r in remote) r.itemId: r.folderModified,
          for (final String id in listedOnly) id: null,
        }
      : null,
  devicesChecked: devicesChecked,
  details: <String, RemoteItem>{for (final RemoteItem r in remote) r.itemId: r},
  freshDetails: allFresh ? remote.map((RemoteItem r) => r.itemId).toSet() : <String>{},
  outbox: outbox,
  inbox: inbox,
  seen: <String>{...seen, ...received.keys},
  received: received,
  serverReachable: serverReachable,
  routes: routes,
  directFailed: directFailed,
  directRefused: directRefused,
  skipped: skipped,
  rejectedAcks: rejectedAcks,
  cancelNotified: cancelNotified,
  directRetries: directRetries,
  upgradeFailed: upgradeFailed,
  foreground: foreground,
  askAbove: metered ? askLimit : null,
  webdavMax: webdavMax,
  uploadWait: wait,
);

List<String> plan(SyncSnapshot s) => decide(s).map((SyncAction a) => a.toString()).toList();

void main() {
  group('Laufbeginn', () {
    test('erst Elementliste, dann Geräteliste, dann Elemente', () {
      expect(plan(snap(listed: false)), <String>['FetchListing']);
      expect(plan(snap(devicesChecked: false, listedOnly: <String>[x])), <String>[
        'RefreshDevices',
      ]);
      expect(plan(snap(listedOnly: <String>[x])), <String>['FetchItemDetail($x)']);
      expect(plan(snap()), isEmpty);
    });
  });

  group('Aufräumen (PROTOCOL §5)', () {
    const Duration min = Duration(minutes: 1);
    const Duration hour = Duration(hours: 1);
    const Duration day = Duration(days: 1);
    final Manifest toBoth = manifest(recipients: <String>[me, tab]);
    final Manifest notMine = manifest(recipients: <String>[tab]);
    final Manifest clip = manifest(clipboard: true, ttlSec: 120);
    final Manifest greedy = manifest(ttlSec: 60 * 60 * 24 * 365);

    final List<(String, RemoteItem, Duration, CleanupVerdict)> table =
        <(String, RemoteItem, Duration, CleanupVerdict)>[
          ('frisch, niemand hat bestätigt', remoteItem(m: toBoth), min, CleanupVerdict.keep),
          (
            'nur einer von zwei hat bestätigt',
            remoteItem(m: toBoth, acks: <String, DateTime?>{me: t0}),
            min,
            CleanupVerdict.keep,
          ),
          (
            'alle bestätigt, ich bin Empfänger, Daten liegen noch → Daten löschen',
            remoteItem(m: toBoth, acks: <String, DateTime?>{me: t0, tab: t0}),
            min,
            CleanupVerdict.deleteChunks,
          ),
          (
            'alle bestätigt, Daten schon weg → warten auf den Sender',
            remoteItem(
              m: toBoth,
              acks: <String, DateTime?>{me: t0, tab: t0},
              chunks: const <int, int>{},
            ),
            min,
            CleanupVerdict.keep,
          ),
          (
            'alle bestätigt, ich bin NICHT Empfänger → Daten nicht anfassen',
            remoteItem(m: notMine, acks: <String, DateTime?>{tab: t0}),
            min,
            CleanupVerdict.keep,
          ),
          (
            'alle bestätigt, jüngste Bestätigung 59 min alt → noch nicht',
            remoteItem(m: notMine, acks: <String, DateTime?>{tab: t0}, chunks: const <int, int>{}),
            min * 59,
            CleanupVerdict.keep,
          ),
          (
            'alle bestätigt, jüngste Bestätigung über 60 min alt → Ordner löschen',
            remoteItem(m: notMine, acks: <String, DateTime?>{tab: t0}),
            min * 61,
            CleanupVerdict.deleteFolder,
          ),
          (
            'zwei Bestätigungen, eine alt, eine jung → noch nicht',
            remoteItem(
              m: toBoth,
              acks: <String, DateTime?>{me: t0, tab: t0.add(hour)},
              chunks: const <int, int>{},
            ),
            min * 90,
            CleanupVerdict.keep,
          ),
          ('nicht abgeholt, 6 Tage alt', remoteItem(m: toBoth), day * 6, CleanupVerdict.keep),
          (
            'nicht abgeholt, über 7 Tage alt → Ordner löschen',
            remoteItem(m: toBoth),
            day * 7 + min,
            CleanupVerdict.deleteFolder,
          ),
          ('Zwischenablage, 1 min alt', remoteItem(m: clip), min, CleanupVerdict.keep),
          (
            'Zwischenablage, über 2 min alt → Ordner löschen',
            remoteItem(m: clip),
            min * 2 + const Duration(seconds: 1),
            CleanupVerdict.deleteFolder,
          ),
          (
            'Manifest verlangt 1 Jahr Liegezeit → trotzdem nach 7 Tagen weg',
            remoteItem(m: greedy),
            day * 8,
            CleanupVerdict.deleteFolder,
          ),
          (
            'kein Manifest, 23 h alt (Upload läuft evtl. noch)',
            remoteItem(status: ManifestStatus.missing),
            hour * 23,
            CleanupVerdict.keep,
          ),
          (
            'kein Manifest, über 24 h alt → Ordner löschen',
            remoteItem(status: ManifestStatus.missing),
            hour * 25,
            CleanupVerdict.deleteFolder,
          ),
          (
            'Manifest nicht lesbar, 6 Tage alt',
            remoteItem(status: ManifestStatus.undecryptable),
            day * 6,
            CleanupVerdict.keep,
          ),
          (
            'Manifest nicht lesbar, über 7 Tage alt → Ordner löschen',
            remoteItem(status: ManifestStatus.badSignature),
            day * 8,
            CleanupVerdict.deleteFolder,
          ),
        ];

    for (final (String name, RemoteItem item, Duration after, CleanupVerdict expected) in table) {
      test(name, () {
        expect(cleanupVerdict(item, serverNow: t0.add(after), selfId: me), expected);
      });
    }

    test('decide setzt die Urteile um', () {
      final RemoteItem old = remoteItem(
        m: manifest(id: y, recipients: <String>[tab]),
      );
      final RemoteItem done = remoteItem(
        m: manifest(id: z),
        acks: <String, DateTime?>{me: t0.add(const Duration(days: 8))},
        modified: t0.add(const Duration(days: 8)),
      );
      expect(
        plan(
          snap(after: const Duration(days: 8), remote: <RemoteItem>[old, done], seen: <String>{z}),
        ),
        <String>['DeleteRemoteItem($y)', 'DeleteRemoteChunks($z)'],
      );
    });
  });

  group('Eingang: laden, anbieten oder warten (PLAN D9, D11, D12)', () {
    final Manifest targeted = manifest();
    final Manifest toAll = manifest(recipients: <String>[me, tab]);
    final Manifest clipToAll = manifest(
      recipients: <String>[me, tab],
      clipboard: true,
      ttlSec: 120,
    );
    final Manifest bigTargeted = manifest(size: 31 * mb);
    final Manifest bigToAll = manifest(size: 31 * mb, recipients: <String>[me, tab]);
    final Manifest notMine = manifest(recipients: <String>[tab]);

    final List<(String, SyncSnapshot, List<String>)> table = <(String, SyncSnapshot, List<String>)>[
      (
        'gezielt an mich, App im Hintergrund → laden',
        snap(remote: <RemoteItem>[remoteItem(m: targeted)]),
        <String>['DownloadItem($x)'],
      ),
      (
        'an alle, Hintergrund → nur anbieten',
        snap(remote: <RemoteItem>[remoteItem(m: toAll)]),
        <String>['OfferIncoming($x)'],
      ),
      (
        'an alle, Vordergrund → laden',
        snap(remote: <RemoteItem>[remoteItem(m: toAll)], foreground: true),
        <String>['DownloadItem($x)'],
      ),
      (
        'Zwischenablage an alle, Hintergrund → laden',
        snap(remote: <RemoteItem>[remoteItem(m: clipToAll)]),
        <String>['DownloadItem($x)'],
      ),
      (
        'nicht an mich → nichts',
        snap(remote: <RemoteItem>[remoteItem(m: notMine)], foreground: true),
        <String>[],
      ),
      (
        'gezielt, über 30 MB, getaktetes Netz → anbieten statt laden',
        snap(remote: <RemoteItem>[remoteItem(m: bigTargeted)], metered: true),
        <String>['OfferIncoming($x)'],
      ),
      (
        'gezielt, über 30 MB, WLAN → laden',
        snap(remote: <RemoteItem>[remoteItem(m: bigTargeted)]),
        <String>['DownloadItem($x)'],
      ),
      (
        'schon angeboten, weiter Hintergrund → warten',
        snap(
          remote: <RemoteItem>[remoteItem(m: toAll)],
          inbox: <InboxEntry>[inboxEntry(toAll, InboxStatus.offered)],
        ),
        <String>[],
      ),
      (
        'angeboten, App kommt in den Vordergrund → laden',
        snap(
          remote: <RemoteItem>[remoteItem(m: toAll)],
          inbox: <InboxEntry>[inboxEntry(toAll, InboxStatus.offered)],
          foreground: true,
        ),
        <String>['DownloadItem($x)'],
      ),
      (
        'angeboten, Nutzer tippt „Herunterladen" → laden',
        snap(
          remote: <RemoteItem>[remoteItem(m: toAll)],
          inbox: <InboxEntry>[inboxEntry(toAll, InboxStatus.offered, userRequested: true)],
        ),
        <String>['DownloadItem($x)'],
      ),
      (
        'über 30 MB, getaktet, Nutzer tippt „Herunterladen" → laden (ausdrücklicher Wunsch)',
        snap(
          remote: <RemoteItem>[remoteItem(m: bigToAll)],
          inbox: <InboxEntry>[inboxEntry(bigToAll, InboxStatus.offered, userRequested: true)],
          metered: true,
          foreground: true,
        ),
        <String>['DownloadItem($x)'],
      ),
      (
        'über 30 MB, getaktet, Vordergrund, kein Wunsch → warten',
        snap(
          remote: <RemoteItem>[remoteItem(m: bigToAll)],
          inbox: <InboxEntry>[inboxEntry(bigToAll, InboxStatus.offered)],
          metered: true,
          foreground: true,
        ),
        <String>[],
      ),
      (
        'abgebrochener Download → fortsetzen',
        snap(
          remote: <RemoteItem>[remoteItem(m: targeted)],
          inbox: <InboxEntry>[inboxEntry(targeted, InboxStatus.downloading)],
        ),
        <String>['DownloadItem($x)'],
      ),
      (
        'vollständig, noch nicht bestätigt → bestätigen',
        snap(
          remote: <RemoteItem>[remoteItem(m: targeted)],
          inbox: <InboxEntry>[inboxEntry(targeted, InboxStatus.received)],
          seen: <String>{x},
        ),
        <String>['WriteAck($x, remotePresent: true)'],
      ),
      (
        'bestätigt, wartet auf die Plattform → nichts',
        snap(
          remote: <RemoteItem>[
            remoteItem(m: toAll, acks: <String, DateTime?>{me: t0}),
          ],
          inbox: <InboxEntry>[inboxEntry(toAll, InboxStatus.acked)],
          seen: <String>{x},
        ),
        <String>[],
      ),
      (
        'schon gesehen (Replay) → nie erneut laden',
        snap(
          remote: <RemoteItem>[remoteItem(m: targeted)],
          seen: <String>{x},
          foreground: true,
        ),
        <String>[],
      ),
      (
        'Zwischenablage älter als 2 min → nicht laden, sondern löschen',
        snap(
          remote: <RemoteItem>[remoteItem(m: clipToAll)],
          after: const Duration(minutes: 3),
        ),
        <String>['DeleteRemoteItem($x)'],
      ),
      (
        'Manifest nicht lesbar → kein Download',
        snap(
          remote: <RemoteItem>[remoteItem(status: ManifestStatus.undecryptable)],
          foreground: true,
        ),
        <String>[],
      ),
      (
        'Signatur falsch → kein Download',
        snap(
          remote: <RemoteItem>[remoteItem(status: ManifestStatus.badSignature)],
          foreground: true,
        ),
        <String>[],
      ),
      (
        'in diesem Lauf gescheitert → erst im nächsten Lauf wieder',
        snap(
          remote: <RemoteItem>[remoteItem(m: targeted)],
          skipped: <String>{x},
        ),
        <String>[],
      ),
    ];

    for (final (String name, SyncSnapshot s, List<String> expected) in table) {
      test(name, () => expect(plan(s), expected));
    }
  });

  test('Absender inzwischen gesperrt → geprüfter Stand von vorher zählt nicht mehr', () {
    final RemoteItem fromMac = remoteItem(m: manifest());
    expect(plan(snap(remote: <RemoteItem>[fromMac])), <String>['DownloadItem($x)']);
    expect(plan(snap(remote: <RemoteItem>[fromMac], trusted: <String>{me, tab})), isEmpty);
    expect(
      plan(snap(remote: <RemoteItem>[fromMac], trusted: <String>{me, tab}, foreground: true)),
      isEmpty,
    );
  });

  group('Altes Element taucht frisch auf (Server spielt es erneut ein)', () {
    // Der Server bestimmt den Zeitstempel der Datei, nicht aber `createdAt` (vom Absender
    // unterschrieben).  Die „gesehen"-Liste reicht nur 14 Tage zurück.
    RemoteItem replayed(Duration age, {bool clipboard = false}) => remoteItem(
      m: manifest(
        createdAt: t0.subtract(age),
        clipboard: clipboard,
        ttlSec: clipboard ? config.clipboardTtlDefaultSeconds : null,
      ),
    );
    const Duration slack = Duration(seconds: 1);

    test('Datei: bis Frist + Uhren-Toleranz laden, danach nicht mehr', () {
      final Duration limit = config.itemMaxAge + config.clockSkewTolerance;
      expect(plan(snap(remote: <RemoteItem>[replayed(limit - slack)])), <String>[
        'DownloadItem($x)',
      ]);
      expect(plan(snap(remote: <RemoteItem>[replayed(limit + slack)])), isEmpty);
      expect(plan(snap(remote: <RemoteItem>[replayed(limit + slack)], foreground: true)), isEmpty);
    });

    test('Zwischenablage: Warten + Frist (je die kurze Frist) + Uhren-Toleranz', () {
      final Duration limit =
          const Duration(seconds: config.clipboardTtlDefaultSeconds) * 2 +
          config.clockSkewTolerance;
      expect(plan(snap(remote: <RemoteItem>[replayed(limit - slack, clipboard: true)])), <String>[
        'DownloadItem($x)',
      ]);
      expect(plan(snap(remote: <RemoteItem>[replayed(limit + slack, clipboard: true)])), isEmpty);
    });

    test('Datum weit in der Zukunft → nicht laden', () {
      expect(
        plan(snap(remote: <RemoteItem>[replayed(-config.clockSkewTolerance + slack)])),
        <String>['DownloadItem($x)'],
      );
      expect(
        plan(snap(remote: <RemoteItem>[replayed(-config.clockSkewTolerance - slack)])),
        isEmpty,
      );
    });

    test('die Lücke nach der „gesehen"-Liste ist geschlossen', () {
      expect(config.itemMaxAge + config.clockSkewTolerance, lessThan(config.seenRetention));
    });

    test('schon angeboten → „Herunterladen" bleibt möglich', () {
      final RemoteItem old = replayed(config.itemMaxAge + config.clockSkewTolerance + slack);
      expect(
        plan(
          snap(
            remote: <RemoteItem>[old],
            inbox: <InboxEntry>[
              inboxEntry(old.manifest!, InboxStatus.offered, userRequested: true),
            ],
          ),
        ),
        <String>['DownloadItem($x)'],
      );
    });
  });

  group('Eingang, dessen Element vom Server verschwunden ist', () {
    final Manifest m = manifest();
    final List<(InboxStatus, List<String>)> table = <(InboxStatus, List<String>)>[
      // Vor Fristende löscht nur der Absender den Ordner → er hat abgebrochen.
      (InboxStatus.offered, <String>['DropIncoming($x, cancelledByPeer)']),
      (InboxStatus.downloading, <String>['DropIncoming($x, cancelledByPeer)']),
      (InboxStatus.received, <String>['WriteAck($x, remotePresent: false)']),
      (InboxStatus.acked, <String>[]),
      (InboxStatus.declined, <String>[]),
    ];
    for (final (InboxStatus status, List<String> expected) in table) {
      test(status.name, () {
        expect(plan(snap(inbox: <InboxEntry>[inboxEntry(m, status)])), expected);
      });
    }
  });

  group('Ausgang (PLAN D7, D9, D18, D29)', () {
    final Manifest mine = manifest(sender: me, recipients: <String>[mac, tab]);
    final Manifest mineShortTtl = manifest(sender: me, recipients: <String>[mac, tab], ttlSec: 120);
    final Manifest mineBig = manifest(sender: me, recipients: <String>[mac], size: 31 * mb);
    final Manifest mineClip = manifest(
      sender: me,
      recipients: <String>[mac],
      clipboard: true,
      ttlSec: 120,
    );
    final Map<String, DateTime> both = <String, DateTime>{mac: t0, tab: t0};

    final List<(String, SyncSnapshot, List<String>)> table = <(String, SyncSnapshot, List<String>)>[
      (
        'Empfänger noch nicht gewählt → warten',
        snap(outbox: <OutboxEntry>[outboxEntry(hasTarget: false)]),
        <String>[],
      ),
      (
        'Empfänger gewählt → vorbereiten',
        snap(outbox: <OutboxEntry>[outboxEntry()]),
        <String>['PrepareOutbox($x)'],
      ),
      (
        'vorbereitet → hochladen',
        snap(outbox: <OutboxEntry>[outboxEntry(prepared: mine)]),
        <String>['UploadItem($x)'],
      ),
      (
        'über 30 MB, getaktetes Netz → warten',
        snap(outbox: <OutboxEntry>[outboxEntry(prepared: mineBig)], metered: true),
        <String>[],
      ),
      (
        'über 30 MB, getaktet, „trotzdem senden" gewählt → hochladen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mineBig, largeApproved: true)],
          metered: true,
        ),
        <String>['UploadItem($x)'],
      ),
      (
        'Zwischenablage, nach 2 min noch nicht hochgeladen → aufgeben',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mineClip)],
          after: const Duration(minutes: 3),
        ),
        <String>['FinishOutbox($x, expired, deleteRemote: false)'],
      ),
      (
        'Datei mit 2 min Frist wartet länger (z. B. auf WLAN) → wartet weiter',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mineShortTtl)],
          after: wait - const Duration(minutes: 1),
        ),
        <String>['UploadItem($x)'],
      ),
      (
        'Datei nach der Wartezeit noch nicht hochgeladen → aufgeben',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mineShortTtl)],
          after: wait + const Duration(minutes: 1),
        ),
        <String>['FinishOutbox($x, expired, deleteRemote: false)'],
      ),
      (
        'Zwischenablage abgelaufen, halber Upload liegt auf dem Server → auch dort löschen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mineClip)],
          listedOnly: <String>[x],
          after: const Duration(minutes: 3),
        ),
        <String>['FinishOutbox($x, expired, deleteRemote: true)'],
      ),
      (
        'hochgeladen → Stand in jedem Lauf frisch holen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true)],
          remote: <RemoteItem>[remoteItem(m: mine)],
          allFresh: false,
        ),
        <String>['FetchItemDetail($x)'],
      ),
      (
        'hochgeladen, noch keine Bestätigung → warten',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true)],
          remote: <RemoteItem>[remoteItem(m: mine)],
        ),
        <String>[],
      ),
      (
        'neue Bestätigung liegt vor → prüfen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true)],
          remote: <RemoteItem>[
            remoteItem(m: mine, acks: <String, DateTime?>{tab: t0}),
          ],
        ),
        <String>['VerifyAcks($x, [$tab])'],
      ),
      (
        'Bestätigung in diesem Lauf als ungültig erkannt → nicht erneut prüfen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true)],
          remote: <RemoteItem>[
            remoteItem(m: mine, acks: <String, DateTime?>{tab: t0}),
          ],
          rejectedAcks: <String>{'$x/$tab'},
        ),
        <String>[],
      ),
      (
        'Bestätigung eines Geräts, das kein Empfänger ist → ignorieren',
        snap(
          outbox: <OutboxEntry>[
            outboxEntry(
              prepared: manifest(sender: me, recipients: <String>[mac]),
              committed: true,
            ),
          ],
          remote: <RemoteItem>[
            remoteItem(
              m: manifest(sender: me, recipients: <String>[mac]),
              acks: <String, DateTime?>{tab: t0},
            ),
          ],
        ),
        <String>[],
      ),
      (
        'alle Empfänger geprüft bestätigt → abschließen und Server aufräumen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true, delivered: both)],
          remote: <RemoteItem>[remoteItem(m: mine)],
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: true)'],
      ),
      (
        'alle bestätigt, Ordner schon von anderen gelöscht → nur lokal abschließen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true, delivered: both)],
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: false)'],
      ),
      (
        'vom Server verschwunden, bevor alle Bestätigungen gesehen wurden',
        snap(outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true)]),
        <String>['FinishOutbox($x, removed, deleteRemote: false)'],
      ),
      (
        'nach 7 Tagen nicht abgeholt → abgelaufen, Server aufräumen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true)],
          remote: <RemoteItem>[remoteItem(m: mine)],
          after: const Duration(days: 8),
        ),
        <String>['FinishOutbox($x, expired, deleteRemote: true)'],
      ),
      (
        'Zwischenablage: Sender löscht die Server-Kopie nach 2 min (D29)',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mineClip, committed: true)],
          remote: <RemoteItem>[remoteItem(m: mineClip)],
          after: const Duration(minutes: 3),
        ),
        <String>['FinishOutbox($x, expired, deleteRemote: true)'],
      ),
      (
        'eigenes Manifest auf dem Server ersetzt oder gelöscht → abschließen',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true)],
          remote: <RemoteItem>[remoteItem(status: ManifestStatus.badSignature)],
        ),
        <String>['FinishOutbox($x, removed, deleteRemote: true)'],
      ),
    ];

    for (final (String name, SyncSnapshot s, List<String> expected) in table) {
      test(name, () => expect(plan(s), expected));
    }
  });

  group('Wann wird der Stand eines fremden Elements neu geholt', () {
    final RemoteItem known = remoteItem(m: manifest(recipients: <String>[tab]));

    test('unbekannt → holen; bekannt und unverändert → nicht', () {
      expect(plan(snap(listedOnly: <String>[y])), <String>['FetchItemDetail($y)']);
      expect(plan(snap(remote: <RemoteItem>[known], allFresh: false)), isEmpty);
    });

    test('Ordner hat sich geändert → holen', () {
      final SyncSnapshot base = snap(remote: <RemoteItem>[known], allFresh: false);
      final SyncSnapshot changed = SyncSnapshot(
        localNow: base.localNow,
        serverNow: base.serverNow,
        selfId: base.selfId,
        trustedIds: base.trustedIds,
        friendIds: base.friendIds,
        friendships: base.friendships,
        remoteItems: <String, DateTime?>{x: t0.add(const Duration(seconds: 5))},
        devicesChecked: true,
        details: base.details,
        freshDetails: base.freshDetails,
        outbox: base.outbox,
        inbox: base.inbox,
        seen: base.seen,
        received: base.received,
        serverReachable: true,
        routes: base.routes,
        directFailed: base.directFailed,
        directRefused: base.directRefused,
        skipped: base.skipped,
        rejectedAcks: base.rejectedAcks,
        cancelNotified: base.cancelNotified,
        directRetries: base.directRetries,
        upgradeFailed: base.upgradeFailed,
        foreground: false,
        askAbove: null,
        webdavMax: base.webdavMax,
        uploadWait: base.uploadWait,
      );
      expect(plan(changed), <String>['FetchItemDetail($x)']);
    });

    test('älter als das Prüfintervall → holen', () {
      expect(
        plan(
          snap(remote: <RemoteItem>[known], allFresh: false, after: config.remoteRecheckInterval),
        ),
        <String>['FetchItemDetail($x)'],
      );
    });

    test('noch ohne Manifest und gerade erst aktiv → jeden Lauf holen', () {
      // WHY: der Ordner-Zeitstempel hat Sekundenauflösung; ein Manifest, das in derselben
      // Sekunde dazukommt, bliebe sonst bis zum Prüfintervall unbemerkt (Zwischenablage
      // wäre dann schon abgelaufen).
      final RemoteItem uploading = remoteItem(status: ManifestStatus.missing);
      expect(plan(snap(remote: <RemoteItem>[uploading], allFresh: false)), <String>[
        'FetchItemDetail($x)',
      ]);
      // In diesem Lauf schon geholt → keine Schleife.
      expect(plan(snap(remote: <RemoteItem>[uploading])), isEmpty);
      // Liegt schon länger still (abgebrochener Upload) → nur noch im Prüfintervall.
      final RemoteItem stale = remoteItem(
        status: ManifestStatus.missing,
        fetchedAt: t0.add(config.incompleteFastRecheck),
      );
      expect(
        plan(
          snap(
            remote: <RemoteItem>[stale],
            allFresh: false,
            after: config.incompleteFastRecheck + const Duration(seconds: 1),
          ),
        ),
        isEmpty,
      );
    });

    test('Absender unbekannt: erst neu prüfen, wenn er vertraut ist', () {
      final RemoteItem unknown = remoteItem(
        status: ManifestStatus.unknownSender,
        claimedSender: tab,
      );
      expect(
        plan(snap(remote: <RemoteItem>[unknown], allFresh: false, trusted: <String>{me, mac})),
        isEmpty,
      );
      expect(plan(snap(remote: <RemoteItem>[unknown], allFresh: false)), <String>[
        'FetchItemDetail($x)',
      ]);
      // In diesem Lauf schon geholt → keine Schleife.
      expect(plan(snap(remote: <RemoteItem>[unknown])), isEmpty);
    });
  });

  group('Reihenfolge', () {
    test('erst Wissen, dann kleine Schritte, dann Übertragungen nach Größe', () {
      final Manifest bigIn = manifest(id: x, size: 500 * mb);
      final Manifest smallOut = manifest(id: y, sender: me, recipients: <String>[mac], size: 10);
      final Manifest received = manifest(id: z);
      expect(
        plan(
          snap(
            remote: <RemoteItem>[
              remoteItem(m: bigIn),
              remoteItem(m: received),
            ],
            listedOnly: <String>['dddddddddddddddddddddddddddddddd'],
            outbox: <OutboxEntry>[outboxEntry(id: y, prepared: smallOut)],
            inbox: <InboxEntry>[inboxEntry(received, InboxStatus.received)],
          ),
        ),
        <String>[
          'FetchItemDetail(dddddddddddddddddddddddddddddddd)',
          'WriteAck($z, remotePresent: true)',
          'UploadItem($y)',
          'DownloadItem($x)',
        ],
      );
    });

    test('höchstens ein Schritt je Element', () {
      final Manifest m = manifest(recipients: <String>[me, tab]);
      final List<SyncAction> actions = decide(
        snap(
          remote: <RemoteItem>[
            remoteItem(m: m, acks: <String, DateTime?>{tab: t0}),
          ],
          foreground: true,
        ),
      );
      expect(actions.map((SyncAction a) => a.itemId).toSet().length, actions.length);
    });
  });

  group('Wegwahl beim Senden (PLAN D19, D9)', () {
    final Manifest one = manifest(sender: me, recipients: <String>[mac]);
    final Manifest two = manifest(sender: me, recipients: <String>[mac, tab]);
    final Manifest big = manifest(sender: me, recipients: <String>[mac], size: 31 * mb);
    final Manifest clip = manifest(
      sender: me,
      recipients: <String>[mac],
      clipboard: true,
      ttlSec: 120,
    );
    const Map<String, List<DirectRoute>> macBoth = <String, List<DirectRoute>>{
      mac: <DirectRoute>[tailRoute, lanRoute],
    };
    const Map<String, List<DirectRoute>> macTail = <String, List<DirectRoute>>{
      mac: <DirectRoute>[tailRoute],
    };
    const DirectFailure lanFailed = (itemId: x, deviceId: mac, kind: AddressKind.lan);
    const DirectFailure tailFailed = (itemId: x, deviceId: mac, kind: AddressKind.tailnet);
    List<OutboxEntry> out(
      Manifest m, {
      Map<String, DateTime> delivered = const <String, DateTime>{},
    }) => <OutboxEntry>[outboxEntry(prepared: m, delivered: delivered)];

    final List<(String, SyncSnapshot, List<String>)> table = <(String, SyncSnapshot, List<String>)>[
      (
        'WLAN und Tailnet erreichbar → WLAN',
        snap(outbox: out(one), routes: macBoth),
        <String>['SendDirect($x, $mac, $lanRoute)'],
      ),
      (
        'nur Tailnet erreichbar → Tailnet',
        snap(outbox: out(one), routes: macTail),
        <String>['SendDirect($x, $mac, $tailRoute)'],
      ),
      (
        'WLAN in diesem Lauf abgebrochen → Tailnet',
        snap(outbox: out(one), routes: macBoth, directFailed: <DirectFailure>{lanFailed}),
        <String>['SendDirect($x, $mac, $tailRoute)'],
      ),
      (
        'WLAN und Tailnet abgebrochen → erst nach 1 s erneut versuchen',
        snap(
          outbox: out(one),
          routes: macBoth,
          directFailed: <DirectFailure>{lanFailed, tailFailed},
        ),
        <String>['RetryDirect($x, $mac, 1 s)'],
      ),
      (
        'zweite Runde → 2 s Pause',
        snap(
          outbox: out(one),
          routes: macBoth,
          directFailed: <DirectFailure>{lanFailed, tailFailed},
          directRetries: <DirectTarget, int>{(itemId: x, deviceId: mac): 1},
        ),
        <String>['RetryDirect($x, $mac, 2 s)'],
      ),
      (
        'WLAN und Tailnet abgebrochen, alle Runden vorbei → WebDAV',
        snap(
          outbox: out(one),
          routes: macBoth,
          directFailed: <DirectFailure>{lanFailed, tailFailed},
          directRetries: <DirectTarget, int>{(itemId: x, deviceId: mac): 3},
        ),
        <String>['UploadItem($x)'],
      ),
      (
        'nur WLAN abgebrochen, Tailnet offen → sofort Tailnet, keine Pause',
        snap(outbox: out(one), routes: macBoth, directFailed: <DirectFailure>{lanFailed}),
        <String>['SendDirect($x, $mac, $tailRoute)'],
      ),
      (
        'Abbruch bei einem ANDEREN Element zählt nicht',
        snap(
          outbox: out(one),
          routes: macBoth,
          directFailed: <DirectFailure>{(itemId: y, deviceId: mac, kind: AddressKind.lan)},
        ),
        <String>['SendDirect($x, $mac, $lanRoute)'],
      ),
      (
        'Empfänger lehnt direkt ab (D11) → WebDAV, kein zweiter direkter Weg',
        snap(
          outbox: out(one),
          routes: macBoth,
          directRefused: <DirectRefusal>{(itemId: x, deviceId: mac)},
        ),
        <String>['UploadItem($x)'],
      ),
      ('kein Gerät direkt erreichbar → WebDAV', snap(outbox: out(one)), <String>['UploadItem($x)']),
      (
        'zwei Empfänger, einer direkt erreichbar → erst direkt',
        snap(outbox: out(two), routes: macBoth),
        <String>['SendDirect($x, $mac, $lanRoute)'],
      ),
      (
        'zwei Empfänger, einer direkt beliefert, der andere nicht erreichbar → WebDAV',
        snap(
          outbox: out(two, delivered: <String, DateTime>{mac: t0}),
          routes: macBoth,
        ),
        <String>['UploadItem($x)'],
      ),
      (
        'alle direkt beliefert, nie auf dem Server → abschließen ohne Löschen',
        snap(
          outbox: out(one, delivered: <String, DateTime>{mac: t0}),
          routes: macBoth,
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: false)'],
      ),
      (
        'alle direkt beliefert, Reste eines Uploads auf dem Server → abschließen und löschen',
        snap(
          outbox: out(one, delivered: <String, DateTime>{mac: t0}),
          listedOnly: <String>[x],
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: true)'],
      ),
      (
        'schon auf WebDAV → kein direkter Versuch mehr',
        snap(
          outbox: <OutboxEntry>[outboxEntry(prepared: one, committed: true)],
          remote: <RemoteItem>[remoteItem(m: one)],
          routes: macBoth,
        ),
        <String>[],
      ),
      (
        'über 30 MB, getaktet: im WLAN direkt erlaubt',
        snap(outbox: out(big), routes: macBoth, metered: true),
        <String>['SendDirect($x, $mac, $lanRoute)'],
      ),
      (
        'über 30 MB, getaktet: weder Tailnet noch WebDAV → warten',
        snap(outbox: out(big), routes: macTail, metered: true),
        <String>[],
      ),
      (
        'Zwischenablage nach 2 min → aufgeben statt direkt senden',
        snap(outbox: out(clip), routes: macBoth, after: const Duration(minutes: 3)),
        <String>['FinishOutbox($x, expired, deleteRemote: false)'],
      ),
    ];
    for (final (String name, SyncSnapshot s, List<String> expected) in table) {
      test(name, () => expect(plan(s), expected));
    }

    test('direktes Senden zählt als Übertragung: kleine zuerst', () {
      final Manifest small = manifest(id: y, sender: me, recipients: <String>[mac], size: 10);
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[
              outboxEntry(prepared: big),
              outboxEntry(id: y, prepared: small),
            ],
            routes: macBoth,
          ),
        ),
        <String>['SendDirect($y, $mac, $lanRoute)', 'SendDirect($x, $mac, $lanRoute)'],
      );
    });

    test('über 30 MB, getaktet, „trotzdem senden" gewählt → Tailnet', () {
      final SyncSnapshot s = snap(
        outbox: <OutboxEntry>[outboxEntry(prepared: big, largeApproved: true)],
        routes: macTail,
        metered: true,
      );
      expect(plan(s), <String>['SendDirect($x, $mac, $tailRoute)']);
    });

    test('Rückfrage nennt den Weg, den das Element danach nähme (D9)', () {
      Map<String, HeldWay> held(Map<String, List<DirectRoute>> routes, {bool metered = true}) =>
          heldForSize(snap(outbox: out(big), routes: routes, metered: metered));
      expect(held(macTail), <String, HeldWay>{x: HeldWay.tailnet});
      expect(held(const <String, List<DirectRoute>>{}), <String, HeldWay>{x: HeldWay.webdav});
      expect(held(macBoth), isEmpty, reason: 'WLAN läuft ohne Rückfrage');
      expect(held(macTail, metered: false), isEmpty);
      expect(heldForSize(snap(outbox: out(one), routes: macTail, metered: true)), isEmpty);
    });

    test('Wechsel auf schnelleren Weg (D38)', () {
      final OutboxEntry entry = out(one).single;
      expect(canBeFaster(AddressKind.lan), isFalse);
      expect(canBeFaster(AddressKind.tailnet), isTrue);
      // Auf Tailnet, WLAN frisch erreichbar → wechseln; nur Tailnet → nicht.
      expect(
        fasterDirectRoute(
          entry,
          snap(outbox: out(one), routes: macBoth),
          deviceId: mac,
          current: AddressKind.tailnet,
        ),
        isTrue,
      );
      expect(
        fasterDirectRoute(
          entry,
          snap(
            outbox: out(one),
            routes: <String, List<DirectRoute>>{
              mac: <DirectRoute>[tailRoute],
            },
          ),
          deviceId: mac,
          current: AddressKind.tailnet,
        ),
        isFalse,
      );
      // WebDAV-Upload: direkt nur, wenn ALLE offenen Empfänger erreichbar sind.
      expect(directReachesAll(entry, snap(outbox: out(one), routes: macBoth)), isTrue);
      expect(directReachesAll(entry, snap(outbox: out(one))), isFalse);
      final OutboxEntry toTwo = out(two).single;
      expect(directReachesAll(toTwo, snap(outbox: out(two), routes: macBoth)), isFalse);
      // Direkt abgelehnt → WebDAV bleibt.
      expect(
        directReachesAll(
          entry,
          snap(
            outbox: out(one),
            routes: macBoth,
            directRefused: <DirectRefusal>{(itemId: x, deviceId: mac)},
          ),
        ),
        isFalse,
      );
      // Ein Wechsel nach oben ist in diesem Lauf schon gescheitert → kein Hin und Her.
      final Set<DirectTarget> flapped = <DirectTarget>{(itemId: x, deviceId: mac)};
      expect(
        fasterDirectRoute(
          entry,
          snap(outbox: out(one), routes: macBoth, upgradeFailed: flapped),
          deviceId: mac,
          current: AddressKind.tailnet,
        ),
        isFalse,
      );
      expect(
        directReachesAll(entry, snap(outbox: out(one), routes: macBoth, upgradeFailed: flapped)),
        isFalse,
      );
      // Neu zu prüfen: nur nicht frische Wege, die vor dem aktuellen liegen.
      expect(
        upgradeCandidates(
          known: <DirectRoute>[lanRoute, tailRoute],
          fresh: <DirectRoute>[tailRoute],
          current: AddressKind.tailnet,
        ),
        <DirectRoute>[lanRoute],
      );
      expect(
        upgradeCandidates(
          known: <DirectRoute>[lanRoute, tailRoute],
          fresh: <DirectRoute>[lanRoute],
          current: AddressKind.lan,
        ),
        isEmpty,
      );
      expect(
        upgradeCandidates(
          known: <DirectRoute>[lanRoute, tailRoute],
          fresh: <DirectRoute>[],
          current: null,
        ),
        <DirectRoute>[lanRoute, tailRoute],
      );
    });

    test('größer als die WebDAV-Grenze → nur direkt, kein Hochladen, keine Rückfrage', () {
      const int limit = 30 * mb;
      expect(plan(snap(outbox: out(big), webdavMax: limit)), isEmpty);
      expect(plan(snap(outbox: out(big), routes: macBoth, webdavMax: limit)), <String>[
        'SendDirect($x, $mac, $lanRoute)',
      ]);
      expect(
        heldForSize(snap(outbox: out(big), metered: true, webdavMax: limit)),
        isEmpty,
        reason: 'ohne direkten Weg gibt es nichts zu fragen',
      );
      // WLAN brach in diesem Lauf ab → nächster direkter Weg (Tailscale), nie WebDAV.
      final DirectFailure lanBroke = (itemId: x, deviceId: mac, kind: AddressKind.lan);
      final DirectFailure tailBroke = (itemId: x, deviceId: mac, kind: AddressKind.tailnet);
      expect(
        plan(
          snap(
            outbox: out(big),
            routes: macBoth,
            directFailed: <DirectFailure>{lanBroke},
            webdavMax: limit,
          ),
        ),
        <String>['SendDirect($x, $mac, $tailRoute)'],
      );
      expect(
        plan(
          snap(
            outbox: out(big),
            routes: macBoth,
            directFailed: <DirectFailure>{lanBroke, tailBroke},
            directRetries: <DirectTarget, int>{(itemId: x, deviceId: mac): 3},
            webdavMax: limit,
          ),
        ),
        isEmpty,
      );
      expect(waitsForDirect(out(big).single.state!, limit), isTrue);
      expect(waitsForDirect(out(big).single.state!, 31 * mb), isFalse);
    });
  });

  group('WebDAV nicht erreichbar → nur Schritte ohne Server („lokal zuerst")', () {
    final Manifest one = manifest(sender: me, recipients: <String>[mac]);
    const Map<String, List<DirectRoute>> routes = <String, List<DirectRoute>>{
      mac: <DirectRoute>[lanRoute],
    };
    final List<(String, SyncSnapshot, List<String>)> table = <(String, SyncSnapshot, List<String>)>[
      (
        'nichts zu senden → nichts (keine erneute Anfrage an den Server)',
        snap(serverReachable: false, listed: false),
        <String>[],
      ),
      (
        'neu → vorbereiten mit der bekannten Geräteliste',
        snap(serverReachable: false, listed: false, outbox: <OutboxEntry>[outboxEntry()]),
        <String>['PrepareOutbox($x)'],
      ),
      (
        'vorbereitet, Gerät direkt erreichbar → direkt senden',
        snap(
          serverReachable: false,
          listed: false,
          outbox: <OutboxEntry>[outboxEntry(prepared: one)],
          routes: routes,
        ),
        <String>['SendDirect($x, $mac, $lanRoute)'],
      ),
      (
        'vorbereitet, kein direkter Weg → warten',
        snap(
          serverReachable: false,
          listed: false,
          outbox: <OutboxEntry>[outboxEntry(prepared: one)],
        ),
        <String>[],
      ),
      (
        'direkt beliefert → abschließen ohne Server',
        snap(
          serverReachable: false,
          outbox: <OutboxEntry>[
            outboxEntry(prepared: one, delivered: <String, DateTime>{mac: t0}),
          ],
          listedOnly: <String>[x],
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: false)'],
      ),
      (
        'Server fiel mitten im Lauf aus → der alte Stand zählt nicht mehr',
        snap(
          serverReachable: false,
          remote: <RemoteItem>[remoteItem()],
          inbox: <InboxEntry>[inboxEntry(manifest(id: y), InboxStatus.downloading)],
          outbox: <OutboxEntry>[
            outboxEntry(
              id: z,
              prepared: manifest(id: z, sender: me),
              committed: true,
            ),
          ],
        ),
        <String>[],
      ),
    ];
    for (final (String name, SyncSnapshot s, List<String> expected) in table) {
      test(name, () => expect(plan(s), expected));
    }
  });

  group('Empfangsregel – dieselbe für WebDAV und Direktweg (PLAN D9, D11, D12)', () {
    final Manifest targeted = manifest();
    final Manifest toAll = manifest(recipients: <String>[me, tab]);
    final Manifest bigOne = manifest(size: 31 * mb);
    final Manifest old = manifest(createdAt: t0.subtract(const Duration(days: 9)));
    IncomingVerdict verdict(
      Manifest m, {
      InboxEntry? inbox,
      bool seen = false,
      bool received = false,
      bool foreground = false,
      bool metered = false,
      AddressKind? via = AddressKind.lan,
    }) => incomingVerdict(
      m,
      inbox: inbox,
      seen: seen,
      received: received,
      localNow: t0,
      foreground: foreground,
      askAbove: metered ? askLimit : null,
      via: via,
    );

    test('gezielt → annehmen; an alle nur im Vordergrund', () {
      expect(verdict(targeted), IncomingVerdict.load);
      expect(verdict(toAll), IncomingVerdict.offer);
      expect(verdict(toAll, foreground: true), IncomingVerdict.load);
    });

    test('Größengrenze im getakteten Netz: Tailnet und WebDAV ja, WLAN nein', () {
      expect(verdict(bigOne, metered: true, via: AddressKind.lan), IncomingVerdict.load);
      expect(verdict(bigOne, metered: true, via: AddressKind.tailnet), IncomingVerdict.offer);
      expect(verdict(bigOne, metered: true, via: null), IncomingVerdict.offer);
    });

    test('schon verworfen oder zu alt → nichts; schon empfangen → fertig', () {
      expect(verdict(targeted, seen: true), IncomingVerdict.ignore);
      expect(verdict(old), IncomingVerdict.ignore);
      expect(verdict(targeted, seen: true, received: true), IncomingVerdict.done);
      for (final InboxStatus status in <InboxStatus>[InboxStatus.received, InboxStatus.acked]) {
        expect(verdict(targeted, inbox: inboxEntry(targeted, status)), IncomingVerdict.done);
      }
    });

    test('halb geladen → weiter; angeboten und nicht angetippt → warten', () {
      expect(
        verdict(targeted, inbox: inboxEntry(targeted, InboxStatus.downloading)),
        IncomingVerdict.load,
      );
      expect(verdict(toAll, inbox: inboxEntry(toAll, InboxStatus.offered)), IncomingVerdict.ignore);
      expect(
        verdict(toAll, inbox: inboxEntry(toAll, InboxStatus.offered, userRequested: true)),
        IncomingVerdict.load,
      );
    });
  });

  group('Direkt empfangene Elemente und der Server', () {
    final Manifest m = manifest();
    final DateTime started = t0.subtract(const Duration(hours: 1));

    test('halb direkt empfangen, nicht auf dem Server → bleibt 24 h liegen, dann weg', () {
      final InboxEntry partial = inboxEntry(m, InboxStatus.downloading, directAt: started);
      expect(plan(snap(inbox: <InboxEntry>[partial])), isEmpty);
      expect(plan(snap(inbox: <InboxEntry>[partial], after: const Duration(hours: 24))), <String>[
        'DropIncoming($x, expired)',
      ]);
    });

    test('halb empfangen von einer entfernten Freundschaft → sofort weg (Nacharbeit 5)', () {
      final String ben = 'b' * 32;
      InboxEntry from(String friendId) =>
          inboxEntry(m, InboxStatus.downloading, directAt: started, friendId: friendId);
      expect(plan(snap(inbox: <InboxEntry>[from(ben)], friends: <String>{ben})), isEmpty);
      expect(plan(snap(inbox: <InboxEntry>[from(ben)])), <String>['DropIncoming($x, removed)']);
    });

    test('halb direkt empfangen, taucht auf dem Server auf → dort weiterladen', () {
      expect(
        plan(
          snap(
            remote: <RemoteItem>[remoteItem(m: m)],
            inbox: <InboxEntry>[inboxEntry(m, InboxStatus.downloading, directAt: started)],
          ),
        ),
        <String>['DownloadItem($x)'],
      );
    });

    test('direkt empfangen, Bestätigung fehlt auf dem Server → nachreichen', () {
      final RemoteItem onServer = remoteItem(m: m);
      // Eingang noch da (Plattform hat noch nicht gespeichert) …
      expect(
        plan(
          snap(
            remote: <RemoteItem>[onServer],
            inbox: <InboxEntry>[inboxEntry(m, InboxStatus.acked, receivedAt: t0)],
          ),
        ),
        <String>['ConfirmReceived($x)'],
      );
      // … oder schon gespeichert und aus der Inbox entfernt.
      expect(
        plan(snap(remote: <RemoteItem>[onServer], received: <String, DateTime>{x: t0})),
        <String>['ConfirmReceived($x)'],
      );
    });

    test('Bestätigung liegt schon dort → nichts nachreichen', () {
      expect(
        plan(
          snap(
            remote: <RemoteItem>[
              remoteItem(
                m: manifest(recipients: <String>[me, tab]),
                acks: <String, DateTime?>{me: t0},
              ),
            ],
            received: <String, DateTime>{x: t0},
          ),
        ),
        isEmpty,
      );
    });

    test('verworfenes Element wird nie bestätigt', () {
      expect(
        plan(
          snap(
            remote: <RemoteItem>[remoteItem(m: m)],
            seen: <String>{x},
          ),
        ),
        isEmpty,
      );
    });
  });

  group('Abbrechen (PROTOCOL §5 „Abbrechen")', () {
    final Manifest mine = manifest(sender: me, recipients: <String>[mac, tab]);
    final Manifest incoming = manifest();
    // Frist 7 Tage + Toleranz für Uhrabweichung 24 h.
    const Duration afterLifetime = Duration(days: 9);

    test('eigenes Element abgebrochen: unvorbereitet, ohne Empfänger, auf dem Server', () {
      expect(
        plan(snap(outbox: <OutboxEntry>[outboxEntry(hasTarget: false, cancelled: true)])),
        <String>['FinishOutbox($x, cancelled, deleteRemote: false)'],
      );
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true, cancelled: true)],
            remote: <RemoteItem>[remoteItem(m: mine)],
          ),
        ),
        <String>['FinishOutbox($x, cancelled, deleteRemote: true)'],
      );
    });

    test('abgebrochen, fertig auf dem Server, Server weg → warten (sonst lädt es noch wer)', () {
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[outboxEntry(prepared: mine, committed: true, cancelled: true)],
            serverReachable: false,
          ),
        ),
        isEmpty,
      );
      // Nicht als fertig vermerkt, aber passt auf WebDAV: die Antwort auf das MOVE kann
      // verloren sein → ebenfalls warten.
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[outboxEntry(prepared: mine, cancelled: true)],
            serverReachable: false,
          ),
        ),
        isEmpty,
      );
      // Zu groß für WebDAV: lag nie dort → sofort abschließen.
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[outboxEntry(prepared: mine, cancelled: true)],
            serverReachable: false,
            webdavMax: 1,
          ),
        ),
        <String>['FinishOutbox($x, cancelled, deleteRemote: false)'],
      );
    });

    test('abgebrochen, aber schon überall angekommen → „angekommen"', () {
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[
              outboxEntry(
                prepared: mine,
                delivered: <String, DateTime>{mac: t0, tab: t0},
                cancelled: true,
              ),
            ],
          ),
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: false)'],
      );
    });

    test('Absagen beim Sender: alle → vom Empfänger abgebrochen; gemischt → angekommen', () {
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[
              outboxEntry(prepared: mine, declined: <String>{mac, tab}),
            ],
          ),
        ),
        <String>['FinishOutbox($x, cancelledByPeer, deleteRemote: false)'],
      );
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[
              outboxEntry(
                prepared: mine,
                delivered: <String, DateTime>{mac: t0},
                declined: <String>{tab},
              ),
            ],
          ),
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: false)'],
      );
    });

    test('abgebrochen mit direktem Weg → jedem offenen Empfänger einmal melden', () {
      final Map<String, List<DirectRoute>> routes = <String, List<DirectRoute>>{
        mac: <DirectRoute>[lanRoute],
        tab: <DirectRoute>[tailRoute],
      };
      final OutboxEntry cancelled = outboxEntry(
        prepared: mine,
        cancelled: true,
        delivered: <String, DateTime>{tab: t0},
      );
      expect(plan(snap(outbox: <OutboxEntry>[cancelled], routes: routes)), <String>[
        'NotifyCancel($x, $mac, $lanRoute)',
      ]);
      // Schon gemeldet → nicht noch einmal; danach wie ohne Direktweg.
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[cancelled],
            routes: routes,
            cancelNotified: <CancelNotice>{(itemId: x, deviceId: mac)},
          ),
        ),
        <String>['FinishOutbox($x, delivered, deleteRemote: false)'],
      );
    });

    test('abgebrochen, fertig auf dem Server → erst Bestätigungen prüfen', () {
      final OutboxEntry cancelled = outboxEntry(prepared: mine, committed: true, cancelled: true);
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[cancelled],
            remote: <RemoteItem>[
              remoteItem(m: mine, acks: <String, DateTime?>{tab: t0}),
            ],
            allFresh: false,
          ),
        ),
        <String>['FetchItemDetail($x)'],
      );
      expect(
        plan(
          snap(
            outbox: <OutboxEntry>[cancelled],
            remote: <RemoteItem>[
              remoteItem(m: mine, acks: <String, DateTime?>{tab: t0}),
            ],
          ),
        ),
        <String>['VerifyAcks($x, [$tab])'],
      );
    });

    test('verschwundener Eingang: kurz vor Fristende „abgelaufen", sonst „abgebrochen"', () {
      final InboxEntry entry = inboxEntry(incoming, InboxStatus.downloading);
      final Duration lifetime = itemLifetime(incoming);
      expect(
        vanishedOutcome(entry, t0.add(const Duration(hours: 1))),
        HistoryOutcome.cancelledByPeer,
      );
      expect(
        vanishedOutcome(entry, t0.add(lifetime - config.vanishedNearEnd ~/ 2)),
        HistoryOutcome.expired,
      );
    });

    test(
      'abgesagter Empfänger bekommt nichts mehr direkt; seine Absage wird nicht neu geprüft',
      () {
        expect(
          plan(
            snap(
              outbox: <OutboxEntry>[
                outboxEntry(prepared: mine, declined: <String>{mac}),
              ],
              routes: <String, List<DirectRoute>>{
                mac: <DirectRoute>[lanRoute],
                tab: <DirectRoute>[tailRoute],
              },
            ),
          ),
          <String>['SendDirect($x, $tab, $tailRoute)'],
        );
        expect(
          plan(
            snap(
              outbox: <OutboxEntry>[
                outboxEntry(prepared: mine, committed: true, declined: <String>{mac}),
              ],
              remote: <RemoteItem>[
                remoteItem(m: mine, acks: <String, DateTime?>{mac: t0}),
              ],
            ),
          ),
          isEmpty,
        );
      },
    );

    test('Eingang abgesagt: Absage auf den Server, solange sie dort fehlt', () {
      final InboxEntry declined = inboxEntry(incoming, InboxStatus.declined);
      expect(
        plan(snap(inbox: <InboxEntry>[declined], remote: <RemoteItem>[remoteItem()])),
        <String>['WriteDecline($x)'],
      );
      expect(
        plan(
          snap(
            inbox: <InboxEntry>[declined],
            remote: <RemoteItem>[
              remoteItem(acks: <String, DateTime?>{me: t0}),
            ],
          ),
        ),
        // Absage zählt wie eine Bestätigung: einziger Empfänger fertig → Chunks weg.
        <String>['DeleteRemoteChunks($x)'],
      );
    });

    test('abgesagter Eingang wird nie geladen, auch nicht direkt', () {
      expect(
        incomingVerdict(
          incoming,
          inbox: inboxEntry(incoming, InboxStatus.declined, userRequested: true),
          seen: true,
          received: false,
          localNow: t0,
          foreground: true,
          askAbove: null,
          via: AddressKind.lan,
        ),
        IncomingVerdict.ignore,
      );
    });

    test('nach Fristende: abgesagter Eingang wird vergessen, verschwundener heißt „Frist"', () {
      expect(
        plan(
          snap(
            inbox: <InboxEntry>[inboxEntry(incoming, InboxStatus.declined)],
            after: afterLifetime,
          ),
        ),
        <String>['ForgetDeclined($x)'],
      );
      expect(
        plan(
          snap(
            inbox: <InboxEntry>[inboxEntry(incoming, InboxStatus.downloading)],
            after: afterLifetime,
          ),
        ),
        <String>['DropIncoming($x, expired)'],
      );
    });
  });

  group('Nächstes Fristende (Lauf ohne Abruf-Takt, D29)', () {
    final Manifest clip = manifest(clipboard: true, ttlSec: 30, createdAt: t0);

    test('wartendes Element → Lauf zum Fristende', () {
      final SyncSnapshot s = snap(
        after: const Duration(seconds: 10),
        outbox: <OutboxEntry>[outboxEntry(prepared: clip)],
      );
      expect(nextExpiry(s), t0.add(const Duration(seconds: 30)));
    });

    test('Frist vorbei, Element noch da (Server-Uhr) → erneut nach expiryRecheck', () {
      final SyncSnapshot s = snap(
        after: const Duration(seconds: 40),
        outbox: <OutboxEntry>[outboxEntry(prepared: clip, committed: true)],
      );
      expect(nextExpiry(s), t0.add(const Duration(seconds: 40)).add(config.expiryRecheck));
    });

    test('Datei: vor dem Upload Ende des Wartens, danach Abholfrist ab createdAt', () {
      final Manifest file = manifest(createdAt: t0, ttlSec: 600);
      expect(nextExpiry(snap(outbox: <OutboxEntry>[outboxEntry(prepared: file)])), t0.add(wait));
      expect(
        nextExpiry(snap(outbox: <OutboxEntry>[outboxEntry(prepared: file, committed: true)])),
        t0.add(const Duration(minutes: 10)),
      );
    });

    test('nichts vorbereitet → kein Lauf; frühestes von mehreren gilt', () {
      expect(nextExpiry(snap(outbox: <OutboxEntry>[outboxEntry()])), isNull);
      final Manifest file = manifest(id: y, createdAt: t0);
      final SyncSnapshot s = snap(
        outbox: <OutboxEntry>[
          outboxEntry(id: y, prepared: file),
          outboxEntry(prepared: clip),
        ],
      );
      expect(nextExpiry(s), t0.add(const Duration(seconds: 30)));
    });
  });

  group('Fristen beim Senden (D29)', () {
    const SendTtls ttls = (
      clipboard: Duration(minutes: 2),
      item: Duration(minutes: 10),
      uploadWait: wait,
    );

    test('Zwischenablage an mehrere → Zwischenablage-Frist; sonst die Frist für Dateien', () {
      expect(sendTtl(clipboard: true, recipients: 2, ttls: ttls), ttls.clipboard);
      expect(sendTtl(clipboard: true, recipients: 1, ttls: ttls), ttls.item);
      expect(sendTtl(clipboard: false, recipients: 2, ttls: ttls), ttls.item);
      expect(sendTtl(clipboard: false, recipients: 1, ttls: ttls), ttls.item);
    });

    test('Warten vor dem Upload: Zwischenablage ihre Frist, Datei die Einstellung', () {
      expect(
        uploadWindow(manifest(clipboard: true, ttlSec: 120), fileWait: wait),
        const Duration(minutes: 2),
      );
      expect(uploadWindow(manifest(ttlSec: 600), fileWait: wait), wait);
    });

    test('Annahme beim Empfänger: längstes Warten + Frist, höchstens 7 Tage', () {
      expect(signedLifetime(manifest(clipboard: true, ttlSec: 120)), const Duration(minutes: 4));
      expect(
        signedLifetime(manifest(ttlSec: 600)),
        config.uploadWaitMax + const Duration(minutes: 10),
      );
      expect(signedLifetime(manifest()), config.itemMaxAge);
    });
  });

  group('Freunde: nur direkt im WLAN, nie WebDAV (Plan F_freunde E7, E8)', () {
    final Manifest toFriend = manifest(sender: me, recipients: const <String>[mac]);
    List<OutboxEntry> out({bool cancelled = false}) => <OutboxEntry>[
      outboxEntry(prepared: toFriend, target: SendToFriend(mac), cancelled: cancelled),
    ];
    const Set<String> friends = <String>{mac};
    const Set<String> noGroup = <String>{me};

    test('WLAN erreichbar → direkt', () {
      expect(
        plan(
          snap(
            outbox: out(),
            friends: friends,
            trusted: noGroup,
            routes: <String, List<DirectRoute>>{
              mac: <DirectRoute>[lanRoute, tailRoute],
            },
          ),
        ),
        <String>['SendDirect($x, $mac, $lanRoute)'],
      );
    });

    test('nur Tailnet → wartet (zu Freunden nie Tailnet)', () {
      expect(
        plan(
          snap(
            outbox: out(),
            friends: friends,
            trusted: noGroup,
            routes: <String, List<DirectRoute>>{
              mac: <DirectRoute>[tailRoute],
            },
          ),
        ),
        isEmpty,
      );
    });

    test('kein Weg, Server erreichbar → kein Upload, wartet', () {
      expect(plan(snap(outbox: out(), friends: friends, trusted: noGroup)), isEmpty);
      expect(plan(snap(outbox: out(), friends: friends, trusted: noGroup, metered: true)), isEmpty);
      expect(
        heldForSize(snap(outbox: out(), friends: friends, trusted: noGroup, metered: true)),
        isEmpty,
      );
    });

    test('Wartefrist vorbei → abgelaufen (E8)', () {
      expect(
        plan(
          snap(
            outbox: out(),
            friends: friends,
            trusted: noGroup,
            after: wait + const Duration(seconds: 1),
          ),
        ),
        <String>['FinishOutbox($x, expired, deleteRemote: false)'],
      );
    });

    test('abgebrochen ohne Server → sofort fertig (liegt nie auf WebDAV)', () {
      expect(
        plan(
          snap(
            outbox: out(cancelled: true),
            friends: friends,
            trusted: noGroup,
            serverReachable: false,
          ),
        ),
        <String>['FinishOutbox($x, cancelled, deleteRemote: false)'],
      );
    });

    test('Freund wartet: waitsForFriend', () {
      expect(waitsForFriend(out().single, mac), isTrue);
      expect(waitsForFriend(out().single, tab), isFalse);
      expect(waitsForFriend(out(cancelled: true).single, mac), isFalse);
      expect(waitsForFriend(outboxEntry(prepared: toFriend), mac), isFalse);
    });
  });
}
