// WHAT: Kleiner WebDAV-Client: PROPFIND, GET, PUT, MOVE, DELETE, MKCOL (PLAN §4, PROTOCOL §5).
// WHY: selbst gebaut: nur sechs Aufrufe nötig; jede Antwort wird in der Größe begrenzt, weil der Server nicht vertraut ist (PLAN D1).

import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException, IOException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:simpleshare/core/byte_listener.dart';
import 'package:simpleshare/core/config.dart' as config;
import 'package:simpleshare/core/webdav/server_files.dart';
import 'package:simpleshare/core/webdav/server_url.dart';
import 'package:xml/xml.dart';

export 'package:simpleshare/core/webdav/server_files.dart';

const String _propfindBody =
    '<?xml version="1.0" encoding="utf-8"?>'
    '<d:propfind xmlns:d="DAV:"><d:prop>'
    '<d:resourcetype/><d:getcontentlength/><d:getlastmodified/><d:getetag/>'
    '</d:prop></d:propfind>';
const String _davNamespace = 'DAV:';

class WebDavClient implements ServerFiles {
  WebDavClient({
    required Uri baseUrl,
    required String user,
    required String password,
    http.Client? httpClient,
  }) : _base = baseUrl,
       _authorization = 'Basic ${base64.encode(utf8.encode('$user:$password'))}',
       _http = httpClient ?? http.Client() {
    if (!isAllowedServerUrl(baseUrl)) {
      throw ArgumentError.value(baseUrl.toString(), 'baseUrl', 'nur https erlaubt');
    }
  }

  final Uri _base;
  final String _authorization;
  final http.Client _http;

  @override
  void close() => _http.close();

  /// Inhalt eines Ordners (PROPFIND Depth 1).  `null`, wenn es ihn nicht gibt.
  @override
  Future<DavListing?> list(String dir) async {
    final Uri uri = _uri(dir, collection: true);
    final http.Request request = http.Request('PROPFIND', uri)
      ..headers['Depth'] = '1'
      ..headers['Content-Type'] = 'application/xml; charset=utf-8'
      ..body = _propfindBody;
    final _Response response = await _send(
      request,
      config.metaRequestTimeout,
      config.maxListingBytes,
    );
    if (response.status == 404) {
      return null;
    }
    _expect(response, <int>[207], 'PROPFIND', dir);
    return _parseListing(response, uri);
  }

  /// Dateiinhalt.  `null` bei 404.  Bricht ab, wenn die Antwort größer als [maxBytes] ist.
  /// [onBytes] erfährt jedes empfangene Stück (Fortschritt).
  @override
  Future<Uint8List?> get(
    String path, {
    required int maxBytes,
    Duration? timeout,
    ByteListener onBytes = ignoreBytes,
  }) async {
    final _Response response = await _send(
      http.Request('GET', _uri(path)),
      timeout ?? config.metaRequestTimeout,
      maxBytes,
      onBytes: onBytes,
    );
    if (response.status == 404) {
      return null;
    }
    _expect(response, <int>[200], 'GET', path);
    return response.body;
  }

  /// [onBytes] erfährt jedes gesendete Stück (Fortschritt).
  @override
  Future<void> put(
    String path,
    Uint8List bytes, {
    Duration? timeout,
    ByteListener onBytes = ignoreBytes,
  }) async {
    final _SlicedRequest request = _SlicedRequest('PUT', _uri(path), bytes, onBytes)
      ..headers['Content-Type'] = 'application/octet-stream';
    final _Response response = await _send(
      request,
      timeout ?? config.metaRequestTimeout,
      config.maxMetaBytes,
    );
    _expect(response, <int>[200, 201, 204], 'PUT', path);
  }

  /// Legt die Datei nur an, wenn es sie noch nicht gibt.  `false` = gab es schon.
  /// WHY: zwei Geräte dürfen sich `group.json` nicht gegenseitig überschreiben.
  @override
  Future<bool> putIfAbsent(String path, Uint8List bytes) async {
    final http.Request request = http.Request('PUT', _uri(path))
      ..headers['Content-Type'] = 'application/octet-stream'
      ..headers['If-None-Match'] = '*'
      ..bodyBytes = bytes;
    final _Response response = await _send(request, config.metaRequestTimeout, config.maxMetaBytes);
    if (response.status == 412) {
      return false;
    }
    _expect(response, <int>[200, 201, 204], 'PUT', path);
    return true;
  }

  /// Benennt eine Datei um und überschreibt ein vorhandenes Ziel.
  @override
  Future<void> move(String from, String to) async {
    final http.Request request = http.Request('MOVE', _uri(from))
      ..headers['Destination'] = _uri(to).toString()
      ..headers['Overwrite'] = 'T';
    final _Response response = await _send(request, config.metaRequestTimeout, config.maxMetaBytes);
    _expect(response, <int>[201, 204], 'MOVE', from);
  }

  /// Löscht eine Datei.  Fehlt sie schon, gilt das als Erfolg (idempotent).
  @override
  Future<void> deleteFile(String path) => _delete(_uri(path), path);

  /// Löscht einen Ordner samt Inhalt.  Fehlt er schon, gilt das als Erfolg.
  @override
  Future<void> deleteDir(String dir) => _delete(_uri(dir, collection: true), dir);

  /// Legt einen Ordner an.  `false` = gab es schon.
  @override
  Future<bool> mkcol(String dir) async {
    final _Response response = await _send(
      http.Request('MKCOL', _uri(dir, collection: true)),
      config.metaRequestTimeout,
      config.maxMetaBytes,
    );
    if (response.status == 405) {
      return false;
    }
    _expect(response, <int>[201], 'MKCOL', dir);
    return true;
  }

  Future<void> _delete(Uri uri, String label) async {
    final _Response response = await _send(
      http.Request('DELETE', uri),
      config.metaRequestTimeout,
      config.maxMetaBytes,
    );
    if (response.status != 404) {
      _expect(response, <int>[200, 204], 'DELETE', label);
    }
  }

  Uri _uri(String path, {bool collection = false}) {
    final List<String> segments = <String>[
      ..._base.pathSegments.where((String s) => s.isNotEmpty),
      ...path.split('/').where((String s) => s.isNotEmpty),
      if (collection) '',
    ];
    return _base.replace(pathSegments: segments);
  }

  Future<_Response> _send(
    http.BaseRequest request,
    Duration timeout,
    int maxBytes, {
    ByteListener onBytes = ignoreBytes,
  }) async {
    request.headers['Authorization'] = _authorization;
    try {
      return await _exchange(request, maxBytes, onBytes).timeout(timeout);
    } on TimeoutException {
      throw WebDavNetworkException('Zeitüberschreitung bei ${request.method}');
    } on IOException catch (e) {
      // Socket-, TLS- und HTTP-Fehler der Verbindung.
      throw WebDavNetworkException('Netzwerk: ${e.runtimeType}');
    } on http.ClientException catch (e) {
      throw WebDavNetworkException('Verbindung: ${e.message}');
    }
  }

  Future<_Response> _exchange(http.BaseRequest request, int maxBytes, ByteListener onBytes) async {
    final http.StreamedResponse response = await _http.send(request);
    final BytesBuilder body = BytesBuilder(copy: false);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      // WHY: Fehlerseiten sind beliebig groß und werden nie gebraucht → nicht speichern.
      await response.stream.drain<void>();
      return _Response(response.statusCode, response.headers, Uint8List(0));
    }
    await for (final List<int> part in response.stream) {
      if (body.length + part.length > maxBytes) {
        throw WebDavProtocolException('Antwort auf ${request.method} größer als $maxBytes Bytes');
      }
      body.add(part);
      onBytes(part.length);
    }
    return _Response(response.statusCode, response.headers, body.toBytes());
  }

  void _expect(_Response response, List<int> allowed, String method, String path) {
    if (allowed.contains(response.status)) {
      return;
    }
    if (response.status == 401 || response.status == 403) {
      throw WebDavAuthException('$method $path → ${response.status}');
    }
    throw WebDavStatusException(response.status, method, path);
  }

  DavListing _parseListing(_Response response, Uri requestUri) {
    final String? dateHeader = response.headers['date'];
    if (dateHeader == null) {
      throw const WebDavProtocolException('Antwort ohne Date-Kopf');
    }
    final XmlDocument document;
    final DateTime serverTime;
    try {
      serverTime = HttpDate.parse(dateHeader);
      document = XmlDocument.parse(utf8.decode(response.body));
    } on FormatException catch (e) {
      throw WebDavProtocolException('PROPFIND-Antwort unlesbar: ${e.message}');
    } on HttpException catch (e) {
      throw WebDavProtocolException('Date-Kopf unlesbar: ${e.message}');
    }
    final String selfPath = _normalizePath(requestUri.path);
    DavEntry? self;
    final List<DavEntry> children = <DavEntry>[];
    for (final XmlElement node in document.findAllElements(
      'response',
      namespaceUri: _davNamespace,
    )) {
      final String? href = node.getElement('href', namespaceUri: _davNamespace)?.innerText.trim();
      if (href == null) {
        continue;
      }
      final String path = _normalizePath(Uri.parse(href).path);
      final DavEntry entry = _parseEntry(node, path);
      if (path == selfPath) {
        self = entry;
      } else {
        children.add(entry);
      }
    }
    return DavListing(self: self, children: children, serverTime: serverTime);
  }

  DavEntry _parseEntry(XmlElement response, String path) {
    String? text(String name) =>
        response.findAllElements(name, namespaceUri: _davNamespace).firstOrNull?.innerText.trim();
    final String? modified = text('getlastmodified');
    final String? length = text('getcontentlength');
    final bool isCollection = response
        .findAllElements('collection', namespaceUri: _davNamespace)
        .isNotEmpty;
    DateTime? modifiedAt;
    if (modified != null && modified.isNotEmpty) {
      try {
        modifiedAt = HttpDate.parse(modified);
      } on HttpException {
        throw WebDavProtocolException('getlastmodified unlesbar: $modified');
      }
    }
    return DavEntry(
      name: Uri.decodeComponent(path.split('/').last),
      isCollection: isCollection,
      size: isCollection || length == null ? null : int.tryParse(length),
      modified: modifiedAt,
      etag: text('getetag'),
    );
  }

  /// Ohne Schrägstrich am Ende, damit Ordner mit und ohne gleich verglichen werden.
  static String _normalizePath(String path) =>
      path.endsWith('/') && path.length > 1 ? path.substring(0, path.length - 1) : path;
}

class _Response {
  const _Response(this.status, this.headers, this.body);

  final int status;
  final Map<String, String> headers;
  final Uint8List body;
}

/// PUT, dessen Körper in Stücken rausgeht; nach jedem abgenommenen Stück meldet [_onBytes].
/// WHY: `http.Request` übergibt den Körper am Stück → kein Fortschritt messbar.
/// WHY feste Länge: ohne `Content-Length` sendet `http` „chunked“, das nicht jeder
/// WebDAV-Server annimmt.
class _SlicedRequest extends http.BaseRequest {
  _SlicedRequest(super.method, super.url, this._bytes, this._onBytes) {
    contentLength = _bytes.length;
  }

  final Uint8List _bytes;
  final ByteListener _onBytes;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return http.ByteStream(_slices());
  }

  Stream<List<int>> _slices() async* {
    for (int at = 0; at < _bytes.length; at += config.progressSliceBytes) {
      final int end = (at + config.progressSliceBytes).clamp(0, _bytes.length);
      yield Uint8List.sublistView(_bytes, at, end);
      // Erst nach dem `yield` zählen: dann hat die Leitung das Stück abgenommen.
      _onBytes(end - at);
    }
  }
}
