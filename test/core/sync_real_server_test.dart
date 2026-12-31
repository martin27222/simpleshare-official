// WHAT: Sync Ende-zu-Ende gegen einen fremden WebDAV-Server (wsgidav) mit echter Chunk-Größe.
// WHY: der Test-Nachbau könnte dieselben Irrtümer enthalten wie der Client; hier laufen dieselben Engines gegen eine unabhängige Implementierung, mit Systemuhr und 8-MiB-Chunks.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/crypto/bytes.dart';
import 'package:simpleshare/core/protocol/paths.dart';
import 'package:simpleshare/core/store/models.dart';
import 'package:simpleshare/core/sync/events.dart';
import 'package:simpleshare/core/sync/executor.dart';
import 'package:simpleshare/core/webdav/client.dart';

import '../support/real_webdav.dart';
import '../support/world.dart';

Future<void> main() async {
  final String? wsgidav = await RealWebDav.findExecutable();

  group(
    'Sync gegen wsgidav',
    skip: wsgidav == null ? 'wsgidav nicht installiert (pip install wsgidav cheroot)' : null,
    () {
      late TestWorld world;
      late TestDevice mac;
      late TestDevice phone;

      setUp(() async {
        final RealWebDav real = await RealWebDav.start();
        world = await TestWorld.onServer(real.baseUrl, real.close);
        mac = await world.addDevice('Mac');
        phone = await world.addDevice('Handy');
      });

      Future<List<String>> serverItems() async {
        final DavListing listing = (await mac.dav.list(ServerPaths.itemsDir))!;
        return listing.children.map((DavEntry e) => e.name).toList();
      }

      test('Datei mit zwei Chunks und Zwischenablage-Text: hin, bestätigt, Server leer', () async {
        final Uint8List data = randomBytes(config.chunkBytes + 1024 * 1024);
        final String file = await mac.sendFile(data, to: <TestDevice>[phone], name: 'Film.mp4');
        final String text = await mac.sendText('https://example.org/seite?a=1');

        expect((await mac.sync()).stop, SyncStop.done);
        expect((await serverItems()).toSet(), <String>{file, text});

        expect((await phone.sync()).stop, SyncStop.done);
        expect(await phone.received(file), data);
        expect(utf8.decode(await phone.received(text)), 'https://example.org/seite?a=1');
        expect(phone.eventsOf<ItemReceived>().length, 2);

        expect((await mac.sync()).stop, SyncStop.done);
        expect(
          mac.eventsOf<OutboxFinished>().map((OutboxFinished e) => e.outcome).toSet(),
          <HistoryOutcome>{HistoryOutcome.delivered},
        );
        expect(mac.eventsOf<OutboxFinished>().length, 2);
        expect(await serverItems(), isEmpty);
      });

      test('zweites Gerät lädt „an alle" erst im Vordergrund', () async {
        // Erst ab drei Geräten ist „an alle" nicht dasselbe wie „gezielt an eines" (D11).
        await world.addDevice('Tablet');
        final String id = await mac.sendFile(<int>[1, 2, 3], to: null);
        await mac.sync();
        await phone.sync();
        expect(phone.eventsOf<ItemOffered>().single.entry.itemId, id);
        expect(phone.eventsOf<ItemReceived>(), isEmpty);
        await phone.sync(foreground: true);
        expect(await phone.received(id), <int>[1, 2, 3]);
      });

      test('Adressbuch: hinterlegen, lesen, per `hello` prüfen, danach direkt senden', () async {
        final TestDevice laptop = await world.addDevice('Laptop', direct: true);
        final TestDevice tablet = await world.addDevice('Tablet', direct: true);
        await laptop.direct.discovery.syncAddressBook();
        await tablet.direct.discovery.syncAddressBook();
        expect(tablet.direct.reachability.routes()[laptop.id]?.single.port, laptop.port);

        final String id = await tablet.sendFile(<int>[4, 5, 6], to: <TestDevice>[laptop]);
        expect((await tablet.sync()).stop, SyncStop.done);
        expect(await laptop.received(id), <int>[4, 5, 6]);
        expect(await serverItems(), isEmpty);
      });
    },
  );
}
