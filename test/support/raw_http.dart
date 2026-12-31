// WHAT: Roh-HTTP über einen Socket.
// WHY: die Tests des Direkt-Servers müssen sehen, ob ÜBERHAUPT ein Byte zurückkommt, und von einer anderen Absender-Adresse (127.0.0.x) senden können – beides kann ein fertiger HTTP-Client nicht.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class RawReply {
  const RawReply(this.status, this.body);

  final int status;
  final Uint8List body;
}

/// Sendet beliebige Bytes und liefert alles, was zurückkommt, bis die Gegenseite trennt.
/// Leer = getrennt ohne Antwort.
Future<Uint8List> rawSend(int port, List<int> bytes, {String source = '127.0.0.1'}) async {
  final Socket socket = await Socket.connect('127.0.0.1', port, sourceAddress: source);
  final BytesBuilder received = BytesBuilder();
  try {
    socket.add(bytes);
    await socket.flush();
    await socket.timeout(const Duration(seconds: 10)).forEach(received.add);
  } on SocketException {
    // Zurückgesetzte Verbindung = getrennt ohne (weitere) Antwort.
  } finally {
    socket.destroy();
  }
  return received.takeBytes();
}

/// Eine vollständige HTTP-Anfrage.  `null` = der Server hat ohne ein Byte Antwort getrennt.
Future<RawReply?> rawRequest(
  int port,
  String method,
  String path, {
  Map<String, String> headers = const <String, String>{},
  List<int> body = const <int>[],
  String source = '127.0.0.1',
}) async {
  final String head = <String>[
    '$method $path HTTP/1.1',
    'host: x',
    'connection: close',
    'content-length: ${body.length}',
    for (final MapEntry<String, String> h in headers.entries) '${h.key}: ${h.value}',
    '',
    '',
  ].join('\r\n');
  final Uint8List reply = await rawSend(port, <int>[
    ...ascii.encode(head),
    ...body,
  ], source: source);
  if (reply.isEmpty) {
    return null;
  }
  final int split = _indexOf(reply, ascii.encode('\r\n\r\n'));
  final String statusLine = ascii.decode(reply.sublist(0, reply.indexOf(13)));
  return RawReply(int.parse(statusLine.split(' ')[1]), reply.sublist(split + 4));
}

int _indexOf(Uint8List haystack, List<int> needle) {
  for (int i = 0; i <= haystack.length - needle.length; i++) {
    if (List<int>.generate(needle.length, (int k) => haystack[i + k]).join() == needle.join()) {
      return i;
    }
  }
  throw const FormatException('Antwort ohne Kopf-Ende');
}

/// Zwischenstück vor einem Direkt-Server: reicht alles durch und kappt die Verbindung an einer
/// gewählten Stelle.  Danach bleibt der Weg tot.  WHY: „Abbruch mitten in der Übertragung"
/// lässt sich so wiederholbar herstellen, ohne Sender oder Empfänger anzufassen.
class CuttingProxy {
  CuttingProxy._(this._server, this._targetPort);

  final ServerSocket _server;
  final int _targetPort;
  int _forwarded = 0;
  int? _limit;
  bool _cut = false;

  /// Die Anfrage `commit` kommt noch an, ihre Antwort nicht mehr (verlorene Bestätigung).
  bool dropCommitReply = false;

  int get port => _server.port;

  bool get wasCut => _wasCut;
  bool _wasCut = false;

  /// Kappt, sobald der Sender ab jetzt mehr als [bytes] geschickt hat.
  /// [once] = danach gehen neue Verbindungen wieder durch (kurzer Abriss statt Funkloch).
  void cutAfter(int bytes, {bool once = false}) {
    _limit = _forwarded + bytes;
    _once = once;
  }

  bool _once = false;

  String? _swallowAt;

  /// Die nächste Verbindung, die [pathPart] schickt, verschluckt ab dort alles, ohne zu schließen
  /// (stummer Abriss: WLAN weg ohne Abmeldung).  Andere und spätere Verbindungen gehen durch.
  void swallowAt(String pathPart) => _swallowAt = pathPart;

  String? _holdAt;
  bool _holding = false;
  final Completer<void> _held = Completer<void>();
  final List<void Function()> _waiting = <void Function()>[];

  /// Hält alles an, was der Sender ab der ersten Anfrage mit [pathPart] schickt, bis [release].
  /// WHY: so lässt sich zwischen zwei Chunks sicher etwas tun (z. B. abbrechen), ohne Wettlauf.
  void holdAt(String pathPart) => _holdAt = pathPart;

  /// Erfüllt, sobald [holdAt] gegriffen hat.
  Future<void> get held => _held.future;

  void release() {
    _holding = false;
    _holdAt = null;
    for (final void Function() forward in _waiting) {
      forward();
    }
    _waiting.clear();
  }

  static Future<CuttingProxy> start(int targetPort) async {
    final CuttingProxy proxy = CuttingProxy._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      targetPort,
    );
    proxy._server.listen(proxy._serve);
    return proxy;
  }

  Future<void> close() => _server.close();

  Future<void> _serve(Socket client) async {
    if (_cut) {
      return client.destroy();
    }
    final Socket target;
    try {
      target = await Socket.connect('127.0.0.1', _targetPort);
    } on SocketException {
      // Ziel lauscht nicht mehr (Port zu): wie im echten Netz → Verbindung weg.
      return client.destroy();
    }
    bool mute = false;
    bool swallow = false;
    void end() {
      client.destroy();
      target.destroy();
    }

    void cut() {
      _cut = !_once;
      _limit = _once ? null : _limit;
      _wasCut = true;
      end();
    }

    client.listen(
      (Uint8List data) {
        _forwarded += data.length;
        final int? limit = _limit;
        if (limit != null && _forwarded > limit) {
          return cut();
        }
        mute = mute || (dropCommitReply && latin1.decode(data).contains('/commit '));
        final String? swallowAt = _swallowAt;
        if (swallowAt != null && latin1.decode(data).contains(swallowAt)) {
          _swallowAt = null;
          swallow = true;
        }
        if (swallow) {
          return;
        }
        final String? holdAt = _holdAt;
        if (!_holding && holdAt != null && latin1.decode(data).contains(holdAt)) {
          _holding = true;
          if (!_held.isCompleted) {
            _held.complete();
          }
        }
        if (_holding) {
          _waiting.add(() => target.add(data));
          return;
        }
        target.add(data);
      },
      onDone: end,
      onError: (Object _) => end(),
    );
    target.listen(
      (Uint8List data) => mute ? cut() : client.add(data),
      onDone: end,
      onError: (Object _) => end(),
    );
  }
}
