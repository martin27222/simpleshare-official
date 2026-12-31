// WHAT: Finden (PLAN D22, D23; PROTOCOL §7): bekannte Adressen ansprechen, Adressbuch auf WebDAV, Bescheid sagen, Scan.  Ergebnis sind nur Fakten in `Reachability` – entschieden wird in `decide`.
// WHY: eine Klasse für alle vier Methoden: jede endet im selben Schritt – ein `hello`, dessen Antwort die Identität des Geräts beweist.  Vorher gilt keine Adresse als erreichbar.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/core/clock.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/direct/client.dart';
import 'package:simpleshare/core/direct/ports.dart';
import 'package:simpleshare/core/direct/route.dart';
import 'package:simpleshare/core/discovery/ip_rules.dart';
import 'package:simpleshare/core/discovery/known_addresses.dart';
import 'package:simpleshare/core/discovery/reachability.dart';
import 'package:simpleshare/core/friends/peers.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/log.dart';
import 'package:simpleshare/core/protocol/codec.dart';
import 'package:simpleshare/core/protocol/models.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/local_store.dart';
import 'package:simpleshare/core/webdav/client.dart';

const String _tag = 'discovery';

/// Die eigenen Adressen dieses Geräts.
typedef LocalAddressLookup = Future<List<InternetAddress>> Function();

Future<List<InternetAddress>> systemAddresses() async => <InternetAddress>[
  for (final NetworkInterface interface in await NetworkInterface.list(
    type: InternetAddressType.IPv4,
  ))
    ...interface.addresses,
];

class Discovery {
  Discovery({
    required this.identity,
    required this.store,
    required this.dav,
    required this.client,
    required this.reachability,
    required this.peers,
    required this.policy,
    required this.ownPort,
    this.clock = systemClock,
    this.localAddresses = systemAddresses,
  });

  final Identity identity;
  final LocalStore store;
  final ServerFiles dav;
  final DirectClient client;
  final Reachability reachability;

  /// Wen es zu finden gilt: eigene Geräte und Freunde (PLAN D45).
  final Peers peers;
  final PeerPolicy policy;

  /// Port des eigenen Direkt-Servers; `null` = Direktempfang läuft nicht (PLAN D27).
  final int? Function() ownPort;
  final Clock clock;
  final LocalAddressLookup localAddresses;

  Future<void> _tail = Future<void>.value();
  final Map<String, Future<bool>> _probing = <String, Future<bool>>{};
  final Set<Future<void>> _background = <Future<void>>{};
  final Map<String, String> _presenceSeen = <String, String>{};
  DateTime? _bookReadAt;
  DateTime? _scannedAt;

  /// Fehlgeschlagene `hello` mit Freundesschlüssel je Adresse (`config.friendHelloBudget`).
  final Map<String, ({DateTime since, int count})> _friendFailures =
      <String, ({DateTime since, int count})>{};

  /// Alle Methoden nebeneinander (PLAN D22).  Aufrufen beim Öffnen von App oder Teilen-Dialog und
  /// bei Netzwechsel.  Zwischenergebnisse stehen sofort in [reachability]; niemand muss warten.
  Future<void> refresh() => Future.wait(<Future<void>>[probeKnown(), syncAddressBook(), scan()]);

  /// Wie [refresh], aber auf Wunsch des Nutzers: Adressbuch und Scan ohne Mindestabstand.
  /// WHY Sperrzeiten zurücksetzen statt Schalter in [refresh]: ein Codepfad (Constitution).
  Future<void> refreshNow() {
    _bookReadAt = null;
    _scannedAt = null;
    return refresh();
  }

  /// Prüft genau einen Weg zu einem Gerät (Knopf je Zeile).  LAN ohne Erfolg → zusätzlich Scan.
  /// Ergebnis: Gerät auf diesem Weg erreichbar.
  Future<bool> checkWay(String deviceId, AddressKind kind) async {
    final Peer peer = await _peer(deviceId);
    final List<DirectRoute> routes = _candidates(
      peer,
      await known(),
    ).where((DirectRoute r) => r.kind == kind).toList();
    final List<bool> results = await Future.wait(<Future<bool>>[
      for (final DirectRoute route in routes) _probe(peer, route),
    ]);
    if (results.contains(true) || kind == AddressKind.tailnet) {
      return results.contains(true);
    }
    _scannedAt = null;
    await scan();
    return _hasLanRoute(peer);
  }

  /// Sucht [deviceId] in einem vom Nutzer genannten Bereich (`192.168.1.*`).
  /// Ergebnis: gefundene Adresse (steht dann in den gemerkten LAN-Adressen) oder `null`.
  Future<String?> searchRange(String deviceId, AddressRange range) async {
    final Peer peer = await _peer(deviceId);
    final List<int> ports = _scanPorts(await known(), <String>[deviceId]);
    final List<String> targets = policy.scanTargets(<String>[
      range.seed,
    ], exclude: (await _ownIps()).toSet());
    bool found(DirectRoute r) => r.kind == AddressKind.lan && r.ip.startsWith('${range.prefix}.');
    final List<Peer> missing = <Peer>[peer];
    await _sweep(<DirectRoute>[
      for (final String ip in targets)
        for (final int port in ports) DirectRoute(ip: ip, port: port, kind: AddressKind.lan),
    ], () => reachability.hasFresh(peer.id, found) ? const <Peer>[] : missing);
    return reachability
        .checks(peer.id)
        .where((AddressCheck c) => c.ok && found(c.route))
        .map((AddressCheck c) => c.route.ip)
        .firstOrNull;
  }

  Future<Peer> _peer(String deviceId) async =>
      (await _others()).where((Peer d) => d.id == deviceId).firstOrNull ??
      (throw StateError('Unbekanntes Gerät: $deviceId'));

  // --- Zustand ---

  Future<KnownAddresses> known() async => switch (await store.addresses()) {
    null => KnownAddresses.empty,
    final Map<String, Object?> json => KnownAddresses.fromJson(json),
  };

  /// Lesen-ändern-schreiben von `addresses.json`, nacheinander.
  Future<void> _update(KnownAddresses Function(KnownAddresses current) change) {
    final Future<void> result = _tail.then((_) async {
      await store.saveAddresses(change(await known()).toJson());
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Geräte-Einstellungen (PLAN D23): feste Adressen eintragen, ändern, löschen.
  Future<void> setFixedAddresses(String deviceId, List<String> ips) {
    final String? invalid = ips.where((String ip) => policy.kindOfText(ip) == null).firstOrNull;
    if (invalid != null) {
      throw FormatException('Keine private IPv4-Adresse: $invalid');
    }
    return _update((KnownAddresses k) => k.withDevice(deviceId, k.of(deviceId).withFixed(ips)));
  }

  /// Eigene Geräte und je Freundschaft das gekoppelte Gerät.  WHY nicht die gemeldeten: gesendet
  /// wird an einen Freund nur dorthin; jedes weitere `hello` kostete bei Fremden einen Fehlversuch
  /// (Fable F1).
  Future<List<Peer>> _others() async => <Peer>[
    ...await peers.group(),
    ...await peers.friendships(),
  ];

  /// Adressen, unter denen [peer] gesucht wird.  Freunde nur im WLAN (Plan F_freunde E7).
  List<DirectRoute> _candidates(Peer peer, KnownAddresses addresses) => addresses
      .of(peer.id)
      .candidates(policy)
      .where((DirectRoute r) => !peer.isFriend || r.kind == AddressKind.lan)
      .toList();

  Future<List<String>> _ownIps() async =>
      (await localAddresses())
          .where(policy.allows)
          .map((InternetAddress a) => a.address)
          .toSet()
          .toList()
        ..sort();

  // --- Der eine Schritt, in dem jede Methode endet ---

  /// `hello` an [route]; merkt Ergebnis und – bei Erfolg – die Adresse.
  /// Läuft für dasselbe Ziel schon eine Prüfung, wird deren Ergebnis geteilt.
  Future<bool> _probe(Peer peer, DirectRoute route, {bool budget = true}) {
    final String key = '${peer.id}/$route';
    return _probing[key] ??= _helloAndRemember(
      peer,
      route,
      budget: budget,
    ).whenComplete(() => _finished(key));
  }

  /// Darf noch ein `hello` mit Freundesschlüssel an [ip]?  Ja → Versuch vorab gezählt.  WHY vorab:
  /// gleichzeitige Prüfungen (mehrere Ports, Scan und bekannte Adressen) überzögen sonst das Budget.
  bool _takeFriendBudget(String ip) {
    final DateTime now = clock();
    final ({DateTime since, int count})? used = _friendFailures[ip];
    final bool current = used != null && now.difference(used.since) <= config.directFailureWindow;
    if (current && used.count >= config.friendHelloBudget) {
      return false;
    }
    // WHY abgelaufene weg: die Liste wächst sonst mit jeder je gescannten Adresse.
    _friendFailures.removeWhere(
      (String _, ({DateTime since, int count}) f) =>
          now.difference(f.since) > config.directFailureWindow,
    );
    _friendFailures[ip] = (since: current ? used.since : now, count: current ? used.count + 1 : 1);
    return true;
  }

  /// Erfolg oder keine Verbindung: der vorab gezählte Versuch war kein Fehlversuch beim Gegenüber.
  void _refundFriendBudget(String ip) {
    if (_friendFailures[ip] case (:final DateTime since, :final int count) when count > 0) {
      _friendFailures[ip] = (since: since, count: count - 1);
    }
  }

  // WHY Block statt `=>`: `remove` liefert genau die laufende Prüfung zurück; `whenComplete`
  // würde auf diesen Rückgabewert warten – also auf sich selbst.
  void _finished(String key) {
    _probing.remove(key);
  }

  Future<bool> _helloAndRemember(Peer peer, DirectRoute route, {required bool budget}) async {
    final bool counted = budget && peer.isFriend;
    if (counted && !_takeFriendBudget(route.ip)) {
      return false;
    }
    final HelloProbe probe = await client.probe(route, peer);
    final bool ok = probe.session != null;
    // WHY auch ohne Verbindung zurück: dort hat niemand einen Fehlversuch gezählt (Gerät aus).
    if (counted && (ok || !probe.connected)) {
      _refundFriendBudget(route.ip);
    }
    reachability.record(peer.id, route, ok: ok);
    if (ok) {
      final DateTime at = clock();
      await _update(
        (KnownAddresses k) => k.withDevice(peer.id, k.of(peer.id).withVerified(route, at)),
      );
    }
    return ok;
  }

  // --- Methode 1 + 3: bekannte Adressen ansprechen = Bescheid sagen ---

  /// `hello` an feste Adressen, Tailnet-Adresse und die letzten LAN-Adressen aller Geräte.
  /// Das `hello` trägt den eigenen Port: der Angesprochene erfährt so die neue Adresse dieses Geräts.
  Future<void> probeKnown() async {
    final KnownAddresses addresses = await known();
    await Future.wait(<Future<bool>>[
      for (final Peer peer in await _others())
        for (final DirectRoute route in _candidates(peer, addresses)) _probe(peer, route),
    ]);
  }

  /// Empfänger-Seite von „Bescheid sagen": ein gültiges `hello` von [peer] kam von [address].
  /// Geglaubt wird das erst nach einem eigenen `hello` dorthin.
  void onHello(Peer peer, InternetAddress address, int? port) {
    final AddressKind? kind = policy.kindOf(address);
    // WHY: einen Freund nie über Tailscale (E7), auch wenn sein `hello` von dort käme.  WHY nur
    // das gekoppelte Gerät: Erreichbarkeit und Adressen sind nach Geräte-ID abgelegt; ein Freund
    // könnte sonst mit der gemeldeten ID eines anderen dessen Adresse umlenken (Nacharbeit 2).
    final bool friendOk = !peer.isFriend || (kind == AddressKind.lan && peer.id == peer.friendId);
    if (port == null || kind == null || !friendOk) {
      return;
    }
    final DirectRoute route = DirectRoute(ip: address.address, port: port, kind: kind);
    if (reachability.isFresh(peer.id, route)) {
      return;
    }
    final Future<void> check = _counterCheck(peer, route);
    _background.add(check);
    unawaited(check.whenComplete(() => _background.remove(check)));
  }

  Future<void> _counterCheck(Peer peer, DirectRoute route) async {
    try {
      // WHY ohne Budget: der Absender hat seinen Schlüssel dort eben bewiesen (Nacharbeit 1).
      await _probe(peer, route, budget: false);
    } on Object catch (e) {
      Log.d(_tag, 'Gegenprüfung für ${peer.id} gescheitert: $e');
    }
  }

  /// Fertig, sobald keine Gegenprüfung mehr läuft.  Für sauberes Beenden: danach schreibt
  /// diese Klasse nichts mehr, solange kein neues `hello` eintrifft.
  Future<void> settled() => Future.wait(_background.toList());

  // --- Methode 2: Adressbuch auf WebDAV ---

  /// Eigene Adressen hinterlegen (bei Änderung, höchstens alle 5 min) und die der anderen lesen.
  /// Ein nicht erreichbarer Server ist hier kein Fehler: die anderen Methoden laufen weiter.
  Future<void> syncAddressBook() async {
    try {
      await Future.wait(<Future<void>>[_publishOwn(), _readOthers()]);
    } on WebDavException catch (e) {
      Log.d(_tag, 'Adressbuch nicht erreichbar: ${e.message}');
    }
  }

  Future<void> _publishOwn() async {
    final int? port = ownPort();
    if (port == null) {
      return; // Kein Direktempfang → nichts, was andere ansprechen könnten.
    }
    final List<String> ips = (await _ownIps()).take(config.maxPresenceAddresses).toList();
    final PublishedPresence? last = (await known()).published;
    final DateTime now = clock();
    final bool unchanged = last != null && last.matches(port, ips);
    final bool tooSoon = last != null && now.difference(last.at) < config.presenceMinInterval;
    if (unchanged || tooSoon) {
      return;
    }
    final Presence presence = Presence(
      deviceId: identity.deviceId,
      port: port,
      addrs: <PresenceAddress>[
        for (final String ip in ips) PresenceAddress(ip: ip, kind: policy.kindOfText(ip)!),
      ],
      updatedAt: now,
    );
    await dav.put(
      ServerPaths.presenceFile(identity.deviceId),
      await sealSigned(
        key: identity.keys.meta,
        aad: Aad.presence(identity.deviceId),
        body: presence.toJson(),
        signer: identity.keyPair,
      ),
    );
    await _update(
      (KnownAddresses k) => k.withPublished(PublishedPresence(port: port, ips: ips, at: now)),
    );
  }

  Future<void> _readOthers() async {
    final DateTime now = clock();
    final DateTime? last = _bookReadAt;
    if (last != null && now.difference(last) < config.addressBookReadInterval) {
      return;
    }
    final DavListing? listing = await dav.list(ServerPaths.presenceDir);
    if (listing == null) {
      return;
    }
    _bookReadAt = now;
    // WHY nur die Gruppe: Freunde stehen nicht im Adressbuch auf WebDAV (E7).
    final Map<String, Peer> others = <String, Peer>{
      for (final Peer peer in await peers.group()) peer.id: peer,
    };
    await Future.wait(<Future<void>>[
      for (final DavEntry entry in listing.children)
        if (others[ServerPaths.deviceIdOf(entry.name)] case final Peer peer)
          _readPresence(peer, entry),
    ]);
  }

  Future<void> _readPresence(Peer peer, DavEntry entry) async {
    final String fingerprint =
        entry.etag ?? '${entry.modified?.millisecondsSinceEpoch}-${entry.size}';
    if (_presenceSeen[peer.id] == fingerprint) {
      return;
    }
    final Uint8List? sealed = await dav.get(
      ServerPaths.presenceFile(peer.id),
      maxBytes: config.maxMetaBytes,
    );
    if (sealed == null) {
      return;
    }
    _presenceSeen[peer.id] = fingerprint;
    final Presence presence;
    try {
      final SignedEnvelope envelope = await openSigned(
        key: identity.keys.meta,
        aad: Aad.presence(peer.id),
        sealed: sealed,
      );
      presence = Presence.fromJson(envelope.body);
      // WHY Signatur: ein Gruppenmitglied darf keine Adressen für ein anderes Gerät hinterlegen.
      if (presence.deviceId != peer.id || !await envelope.isSignedBy(peer.device.publicKey)) {
        throw const FormatException('Eintrag gehört nicht zu diesem Gerät');
      }
    } on CodecException catch (e) {
      return Log.d(_tag, 'Adressbuch-Eintrag ${peer.id} verworfen: ${e.message}');
    } on FormatException catch (e) {
      return Log.d(_tag, 'Adressbuch-Eintrag ${peer.id} verworfen: ${e.message}');
    }
    final DateTime? knownAt = (await known()).of(peer.id).presenceAt;
    if (knownAt != null && !presence.updatedAt.isAfter(knownAt)) {
      return; // Nicht neuer als der bekannte Stand (oder vom Server zurückgedreht).
    }
    await _update(
      (KnownAddresses k) => k.withDevice(peer.id, k.of(peer.id).withPresence(presence, policy)),
    );
    await Future.wait(<Future<bool>>[
      for (final DirectRoute route in (await known()).of(peer.id).candidates(policy))
        if (!reachability.isFresh(peer.id, route)) _probe(peer, route),
    ]);
  }

  // --- Methode 4: Scan ---

  bool _hasLanRoute(Peer peer) =>
      reachability.hasFresh(peer.id, (DirectRoute r) => r.kind == AddressKind.lan);

  /// Sucht Geräte ohne frischen LAN-Weg in den /24-Netzen der eigenen und der zuletzt bekannten
  /// LAN-Adressen.  Erst Port prüfen, dann `hello` – und aufhören, sobald alle gefunden sind.
  Future<void> scan() async {
    final DateTime now = clock();
    final DateTime? last = _scannedAt;
    if (last != null && now.difference(last) < config.scanMinInterval) {
      return;
    }
    final List<Peer> unsorted = await _others();
    if (unsorted.every(_hasLanRoute)) {
      return;
    }
    _scannedAt = now;
    final KnownAddresses addresses = await known();
    // WHY zuletzt gesehene Freunde zuerst: je Adresse ist nur `config.friendHelloBudget` Platz;
    // wer oft da ist, wird so auch bei vielen abwesenden Freunden gefunden.  Eigene Geräte zuerst.
    DateTime seen(Peer p) =>
        addresses.of(p.id).lastConfirmed ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final List<Peer> others = <Peer>[
      ...unsorted.where((Peer p) => !p.isFriend),
      ...unsorted.where((Peer p) => p.isFriend).toList()
        ..sort((Peer a, Peer b) => seen(b).compareTo(seen(a))),
    ];
    final List<String> own = await _ownIps();
    final List<String> targets = policy.scanTargets(<String>[
      ...own,
      for (final Peer peer in others) ...addresses.of(peer.id).lan,
    ], exclude: own.toSet());
    final List<int> ports = _scanPorts(addresses, others.map((Peer p) => p.id).toList());
    final List<DirectRoute> routes = <DirectRoute>[
      for (final String ip in targets)
        for (final int port in ports) DirectRoute(ip: ip, port: port, kind: AddressKind.lan),
    ];
    await _sweep(routes, () => others.where((Peer p) => !_hasLanRoute(p)).toList());
  }

  /// Bekannte Ports der Geräte zuerst, dann die festen Ports (anderes Profil, neu gestartet).
  List<int> _scanPorts(KnownAddresses addresses, List<String> deviceIds) => <int>{
    for (final String id in deviceIds) ?addresses.of(id).port,
    ...standardPorts(config.directDefaultPort),
  }.toList();

  /// Spricht [routes] in Gruppen an; hört auf, sobald [stillMissing] leer ist.
  Future<void> _sweep(List<DirectRoute> routes, List<Peer> Function() stillMissing) async {
    for (int start = 0; start < routes.length; start += config.scanParallelism) {
      final List<Peer> missing = stillMissing();
      if (missing.isEmpty) {
        return;
      }
      await Future.wait(<Future<void>>[
        for (final DirectRoute route in routes.skip(start).take(config.scanParallelism))
          _scanOne(route, missing, stillMissing),
      ]);
    }
  }

  Future<void> _scanOne(
    DirectRoute route,
    List<Peer> missing,
    List<Peer> Function() stillMissing,
  ) async {
    if (!await client.canConnect(route)) {
      return;
    }
    // WHY: unter der Adresse eines frisch erreichbaren Geräts wohnt kein Freund; jedes `hello`
    // mit Freundesschlüssel dort wäre für das andere Gerät nur ein Fehlversuch.
    final bool taken = reachability.routes().values.any(
      (List<DirectRoute> routes) => routes.any((DirectRoute r) => r.ip == route.ip),
    );
    for (final Peer peer in missing) {
      if (peer.isFriend && taken) {
        continue;
      }
      if (stillMissing().contains(peer) && await _probe(peer, route)) {
        return;
      }
    }
  }
}
