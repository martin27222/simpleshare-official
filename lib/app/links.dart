// WHAT: „Link für andere" in der App (PLAN_PUBLIC_LINKS): verbindet Einstellungen, Konto und Gruppe mit dem Kern (`core/publiclink`).
// WHY: eigene Datei: der Controller ruft nur diese wenigen Funktionen; wie ein Publisher gebaut und wieder geschlossen wird, steht nur hier.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:simpleshare/app/node.dart';
import 'package:simpleshare/app/settings.dart';
import 'package:simpleshare/core/group/identity.dart';
import 'package:simpleshare/core/group/link_account.dart';
import 'package:simpleshare/core/publiclink/link_payload.dart';
import 'package:simpleshare/core/publiclink/link_publisher.dart';
import 'package:simpleshare/core/publiclink/link_record.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/store/secret_store.dart';
import 'package:simpleshare/core/webdav/client.dart';

/// Upload-Ordner als Adresse unter dem Link-Konto (L1, PLAN D41).
/// WHY unter dem Konto: die Zugangsdaten gehen nur an den Server, zu dem sie gehören.
Uri linkUploadUrl(WebDavAccount account, String uploadDir) => account.baseUrl.replace(
  pathSegments: <String>[
    ...account.baseUrl.pathSegments.where((String s) => s.isNotEmpty),
    ...checkLinkUploadDir(uploadDir).split('/'),
    '',
  ],
);

/// Die Entschlüsselungsseite aus den Assets der App.
Future<Uint8List> loadLinkPage() async =>
    (await rootBundle.load('assets/publiclink/index.html')).buffer.asUint8List();

class LinkService {
  /// [publicHttp] übergeben nur Tests (Nachbau der öffentlichen Website).
  LinkService({required this.node, required this.secrets, required this.page, this.publicHttp});

  final AppNode node;

  /// Hält das Link-Konto (PLAN D41); je Aufruf gelesen → Änderung gilt ohne Neustart.
  final SecretStore secrets;

  /// Die Entschlüsselungsseite (Asset der App).
  final Future<Uint8List> Function() page;

  final http.Client Function()? publicHttp;

  bool get configured => node.settings.linkPublicBase != null;

  /// Prüft eine (noch nicht gespeicherte) Einrichtung (L2) samt Link-Konto.
  Future<LinkProbe> probe(AppSettings candidate, WebDavAccount account) =>
      _with(candidate, account, (LinkPublisher p) => p.probe());

  /// Macht aus [content] die eine Datei für den Link.  Zwischendateien liegen in [workDir].
  Future<LinkPayload> prepare(LinkContent content, Directory workDir) =>
      prepareLinkPayload(content, workDir, node.clock());

  Future<LinkRecord> publish(LinkPayload payload, {void Function(int, int)? progress}) {
    final AppSettings settings = node.settings;
    return _withStored(
      settings,
      (LinkPublisher p) => p.publish(payload, ttlDays: settings.linkTtlDays, progress: progress),
    );
  }

  Future<List<LinkRecord>> records() =>
      _withStored(node.settings, (LinkPublisher p) => p.records());

  Future<void> revoke(LinkRecord record) =>
      _withStored(node.settings, (LinkPublisher p) => p.revoke(record));

  /// Erreicht dieses Gerät die Daten von [record] (gleiche öffentliche Adresse)?
  bool isOwnSite(LinkRecord record) => switch (node.settings.linkPublicBase) {
    null => false,
    final String base => record.isOnSite(Uri.parse(base)),
  };

  /// Tägliche Pflege.  `null`, wenn nicht eingerichtet.
  Future<LinkMaintenance?> maintain() async =>
      configured ? _withStored(node.settings, (LinkPublisher p) => p.maintain()) : null;

  /// Wie [_with] mit dem gespeicherten Link-Konto (je Aufruf gelesen).
  Future<T> _withStored<T>(AppSettings settings, Future<T> Function(LinkPublisher) action) async =>
      _with(settings, await loadLinkAccount(secrets), action);

  /// Baut einen Publisher aus [settings] und [account] (EINMAL gelesen), führt [action] aus,
  /// schließt alles.
  Future<T> _with<T>(
    AppSettings settings,
    WebDavAccount account,
    Future<T> Function(LinkPublisher) action,
  ) async {
    final String base = settings.linkPublicBase ?? (throw StateError('Link nicht eingerichtet'));
    final Identity identity = node.identity;
    final Map<String, TrustedDevice> trusted =
        (await node.store.trust())?.devices ?? const <String, TrustedDevice>{};
    final WebDavClient upload = WebDavClient(
      baseUrl: linkUploadUrl(account, settings.linkUploadDir),
      user: account.user,
      password: account.password,
    );
    final LinkPublisher publisher = LinkPublisher(
      upload: upload,
      group: node.dav,
      publicBase: Uri.parse(base),
      owner: LinkOwner(
        deviceId: identity.deviceId,
        metaKey: identity.keys.meta,
        signer: identity.keyPair,
      ),
      page: await page(),
      publicKeyOf: (String id) => trusted[id]?.publicKey,
      publicHttp: publicHttp?.call(),
    );
    try {
      return await action(publisher);
    } finally {
      publisher.close();
      upload.close();
    }
  }
}
