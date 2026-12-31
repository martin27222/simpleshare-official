// WHAT: WebDAV-Server im Testprozess mit stellbarer Uhr und Fehler-Einspeisung.
// WHY: Fristen (60 min, 7 Tage) und Abbrüche lassen sich gegen einen echten Server nicht in Sekunden testen.
// Dass er sich wie ein echter Server verhält, prüft `webdav_client_test.dart` (gleiche Tests gegen wsgidav).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class _Node {
  _Node.dir(this.modified) : bytes = null;
  _Node.file(Uint8List this.bytes, this.modified);

  Uint8List? bytes;
  DateTime modified;

  bool get isDir => bytes == null;
}

typedef RequestMatcher = bool Function(String method, String path);

class FakeWebDav {
  FakeWebDav._(this._server, this.user, this.password, this.now) {
    _nodes['/'] = _Node.dir(now);
    _server.listen(_handle);
  }

  static Future<FakeWebDav> start({
    String user = 'user',
    String password = 'pass',
    DateTime? now,
  }) async {
    final HttpServer server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    return FakeWebDav._(server, user, password, now ?? DateTime.utc(2026, 12, 1, 12));
  }

  final HttpServer _server;
  final String user;
  final String password;
  final Map<String, _Node> _nodes = <String, _Node>{};

  /// Serveruhr (Date-Kopf und Änderungszeiten).
  DateTime now;

  /// Alle Aufrufe als „METHODE /pfad".
  final List<String> requests = <String>[];

  /// Läuft vor jeder Antwort und wird abgewartet (z. B. „Nutzer bricht jetzt ab").
  Future<void> Function(String method, String path)? beforeReply;

  RequestMatcher? _failMatcher;
  int _failStatus = 500;
  int _failRemaining = 0;

  Uri get baseUrl => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<void> close() => _server.close(force: true);

  void advance(Duration by) => now = now.add(by);

  /// Die nächsten [times] passenden Aufrufe scheitern mit [status].
  /// Status 0 = Verbindung ohne Antwort trennen.
  void failWhen(RequestMatcher matcher, {int status = 500, int times = 1}) {
    _failMatcher = matcher;
    _failStatus = status;
    _failRemaining = times;
  }

  bool exists(String path) => _nodes.containsKey(_norm(path));

  Uint8List? file(String path) => _nodes[_norm(path)]?.bytes;

  /// Alle Pfade unterhalb von [dir].
  List<String> pathsUnder(String dir) {
    final String prefix = '${_norm(dir)}/';
    return _nodes.keys.where((String p) => p.startsWith(prefix)).toList()..sort();
  }

  /// Legt eine Datei direkt an (auch fehlende Ordner).  Für Angreifer-Szenarien.
  void plant(String path, List<int> bytes) {
    final String p = _norm(path);
    final List<String> parts = p.split('/')..removeAt(0);
    for (int i = 1; i < parts.length; i++) {
      _nodes.putIfAbsent('/${parts.take(i).join('/')}', () => _Node.dir(now));
    }
    _nodes[p] = _Node.file(Uint8List.fromList(bytes), now);
  }

  void remove(String path) {
    final String p = _norm(path);
    _nodes.removeWhere((String key, _) => key == p || key.startsWith('$p/'));
  }

  int count(String method, [String pathPart = '']) =>
      requests.where((String r) => r.startsWith('$method ') && r.contains(pathPart)).length;

  static String _norm(String path) {
    final String withSlash = path.startsWith('/') ? path : '/$path';
    return withSlash.length > 1 && withSlash.endsWith('/')
        ? withSlash.substring(0, withSlash.length - 1)
        : withSlash;
  }

  static String _parent(String path) {
    final int cut = path.lastIndexOf('/');
    return cut <= 0 ? '/' : path.substring(0, cut);
  }

  Future<void> _handle(HttpRequest request) async {
    final String path = _norm(Uri.decodeFull(request.uri.path));
    final String method = request.method;
    requests.add('$method $path');
    final Uint8List body = await _readAll(request);
    await beforeReply?.call(method, path);
    final HttpResponse response = request.response;
    response.headers.set(HttpHeaders.dateHeader, HttpDate.format(now));

    if (_failRemaining > 0 && (_failMatcher?.call(method, path) ?? false)) {
      _failRemaining--;
      if (_failStatus == 0) {
        final Socket socket = await response.detachSocket(writeHeaders: false);
        socket.destroy();
        return;
      }
      return _reply(response, _failStatus);
    }
    final String expectedAuth = 'Basic ${base64.encode(utf8.encode('$user:$password'))}';
    if (request.headers.value(HttpHeaders.authorizationHeader) != expectedAuth) {
      response.headers.set(HttpHeaders.wwwAuthenticateHeader, 'Basic realm="test"');
      return _reply(response, 401);
    }
    switch (method) {
      case 'PROPFIND':
        return _propfind(response, path);
      case 'GET':
        final _Node? node = _nodes[path];
        if (node == null || node.isDir) {
          return _reply(response, 404);
        }
        response.statusCode = 200;
        response.add(node.bytes!);
        return response.close();
      case 'PUT':
        return _reply(response, _put(request, path, body));
      case 'MKCOL':
        return _reply(response, _mkcol(path));
      case 'MOVE':
        return _reply(response, _move(request, path));
      case 'DELETE':
        if (!_nodes.containsKey(path)) {
          return _reply(response, 404);
        }
        remove(path);
        _nodes[_parent(path)]?.modified = now;
        return _reply(response, 204);
      default:
        return _reply(response, 405);
    }
  }

  int _put(HttpRequest request, String path, Uint8List body) {
    final _Node? parent = _nodes[_parent(path)];
    if (parent == null || !parent.isDir) {
      return 409;
    }
    final bool existed = _nodes.containsKey(path);
    if (existed && request.headers.value(HttpHeaders.ifNoneMatchHeader) == '*') {
      return 412;
    }
    _nodes[path] = _Node.file(body, now);
    if (!existed) {
      parent.modified = now;
    }
    return existed ? 204 : 201;
  }

  int _mkcol(String path) {
    if (_nodes.containsKey(path)) {
      return 405;
    }
    final _Node? parent = _nodes[_parent(path)];
    if (parent == null || !parent.isDir) {
      return 409;
    }
    _nodes[path] = _Node.dir(now);
    parent.modified = now;
    return 201;
  }

  int _move(HttpRequest request, String path) {
    final _Node? source = _nodes[path];
    final String? destination = request.headers.value('destination');
    if (source == null) {
      return 404;
    }
    if (destination == null || source.isDir) {
      return 400;
    }
    final String target = _norm(Uri.decodeFull(Uri.parse(destination).path));
    final _Node? parent = _nodes[_parent(target)];
    if (parent == null || !parent.isDir) {
      return 409;
    }
    final bool existed = _nodes.containsKey(target);
    if (existed && request.headers.value('overwrite') == 'F') {
      return 412;
    }
    _nodes.remove(path);
    _nodes[target] = _Node.file(source.bytes!, now);
    parent.modified = now;
    return existed ? 204 : 201;
  }

  Future<void> _propfind(HttpResponse response, String path) {
    final _Node? node = _nodes[path];
    if (node == null) {
      return _reply(response, 404);
    }
    final String prefix = path == '/' ? '/' : '$path/';
    final Iterable<String> children = node.isDir
        ? _nodes.keys.where(
            (String p) =>
                p != path && p.startsWith(prefix) && !p.substring(prefix.length).contains('/'),
          )
        : const <String>[];
    final StringBuffer xml = StringBuffer(
      '<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">',
    );
    for (final String p in <String>[path, ...children]) {
      final _Node n = _nodes[p]!;
      final String href = Uri(path: n.isDir && p != '/' ? '$p/' : p).toString();
      xml
        ..write('<D:response><D:href>$href</D:href><D:propstat><D:prop>')
        ..write(n.isDir ? '<D:resourcetype><D:collection/></D:resourcetype>' : '<D:resourcetype/>')
        ..write('<D:getlastmodified>${HttpDate.format(n.modified)}</D:getlastmodified>');
      if (!n.isDir) {
        xml
          ..write('<D:getcontentlength>${n.bytes!.length}</D:getcontentlength>')
          ..write(
            '<D:getetag>"${n.modified.millisecondsSinceEpoch}-${n.bytes!.length}"</D:getetag>',
          );
      }
      xml.write('</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>');
    }
    xml.write('</D:multistatus>');
    response
      ..statusCode = 207
      ..headers.contentType = ContentType('application', 'xml', charset: 'utf-8')
      ..write(xml);
    return response.close();
  }

  static Future<void> _reply(HttpResponse response, int status) {
    response.statusCode = status;
    return response.close();
  }

  static Future<Uint8List> _readAll(HttpRequest request) async {
    final BytesBuilder builder = BytesBuilder(copy: false);
    await request.forEach(builder.add);
    return builder.toBytes();
  }
}
