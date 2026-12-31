// WHAT: Test-Gegenstelle für die Browser-Seite (PLAN D42): spricht das Format aus `browser_wire.dart` wie `assets/browser/wire.js`, aber in Dart – für Manipulationen, die die Seite nie sendet.
// WHY: die echte Seite sendet nur gültige Daten; Angriffe auf den Server brauchen eine eigene Gegenstelle.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:simpleshare/core/browser/browser_wire.dart';

class Reply {
  Reply(this.status, this.headers, this.body);

  final int status;
  final HttpHeaders headers;
  final Uint8List body;

  String get text => utf8.decode(body);
}

class BrowserClient {
  BrowserClient(this.url)
    : wire = WireSession(key: parseSessionKey(url.fragment), token: url.pathSegments.first);

  final Uri url;
  final WireSession wire;

  Uri get base => url.removeFragment();

  Future<Reply> call(String method, String path, {List<int>? body}) async {
    final HttpClient client = HttpClient();
    try {
      final HttpClientRequest request = await client.openUrl(method, base.resolve(path));
      if (body != null) {
        request.contentLength = body.length;
        request.add(body);
      }
      final HttpClientResponse response = await request.close();
      final BytesBuilder data = BytesBuilder();
      await response.forEach(data.add);
      return Reply(response.statusCode, response.headers, data.takeBytes());
    } finally {
      client.close(force: true);
    }
  }

  static const WireSlot infoUp = WireSlot(WireDirection.up, WireOp.info);
  static const WireSlot infoDown = WireSlot(WireDirection.down, WireOp.info);
  static const WireSlot announceUp = WireSlot(WireDirection.up, WireOp.announce);
  static const WireSlot doneUp = WireSlot(WireDirection.up, WireOp.done);

  static WireSlot chunk(WireDirection d, WireOp op, int file, int chunk, {required bool last}) =>
      WireSlot(d, op, file: file, chunk: chunk, last: last);

  Future<Map<String, Object?>> info() async {
    final Reply r = await call('POST', 'info', body: await wire.seal(infoUp, const <int>[]));
    if (r.status != 200) {
      throw StateError('info: ${r.status}');
    }
    return await wire.openJson(infoDown, r.body) as Map<String, Object?>;
  }

  Future<Reply> announce(Map<String, Object?> json) async =>
      call('POST', 'announce', body: await wire.sealJson(announceUp, json));

  Future<Reply> put(int file, int chunk, List<int> plain, {required bool last}) async => call(
    'PUT',
    'file/$file/$chunk',
    body: await wire.seal(
      BrowserClient.chunk(WireDirection.up, WireOp.file, file, chunk, last: last),
      plain,
    ),
  );

  /// Entschlüsselter Chunk oder [StateError] mit Status.
  Future<Uint8List> get(int file, int chunk, {required bool last}) async {
    final Reply r = await call(
      'POST',
      'get/$file/$chunk',
      body: await wire.seal(
        BrowserClient.chunk(WireDirection.up, WireOp.get, file, chunk, last: last),
        const <int>[],
      ),
    );
    if (r.status != 200) {
      throw StateError('get: ${r.status}');
    }
    return wire.open(
      BrowserClient.chunk(WireDirection.down, WireOp.file, file, chunk, last: last),
      r.body,
    );
  }

  Future<Reply> done() async => call('POST', 'done', body: await wire.seal(doneUp, const <int>[]));
}
