// WHAT: Vorfilter für eingehende Verbindungen: entscheidet vor dem ersten gelesenen Byte, ob ein Socket an den HTTP-Server weitergeht (Direktweg D26, Browser-Seite D42).
// WHY: gemeinsam: beide Server brauchen dieselbe Schranke vor dem HTTP-Parser.

import 'dart:async';
import 'dart:io';

/// Lässt nur Verbindungen durch, die [admit] annimmt – bevor ein Byte gelesen wird.  [admit] gibt
/// den Socket zurück, der weitergeht (ggf. umhüllt, z. B. [TrackedSocket]), oder `null` = trennen.
/// WHY als `ServerSocket`: `HttpServer.listenOn` nimmt genau diesen Typ; so greift die Schranke
/// vor dem HTTP-Parser.  WHY mehrere innere Sockets: der Port wird je erlaubter Netzschnittstelle
/// einzeln geöffnet (PLAN R11), dahinter arbeitet EIN Server mit EINEM Satz Grenzen.
/// WHY Adressen änderbar: schließt nur den lauschenden Socket; schon angenommene Verbindungen
/// (laufende Übertragungen) bleiben offen.
class SocketGate extends Stream<Socket> implements ServerSocket {
  SocketGate(this._admit);

  final Socket? Function(Socket socket) _admit;
  final StreamController<Socket> _merged = StreamController<Socket>();
  final Map<String, (ServerSocket, StreamSubscription<Socket>)> _listeners =
      <String, (ServerSocket, StreamSubscription<Socket>)>{};
  int _port = 0;

  /// Adressen, an denen gerade gelauscht wird.
  List<String> get addresses => _listeners.keys.toList();

  @override
  InternetAddress get address => _listeners.values.first.$1.address;

  @override
  int get port => _port;

  /// Lauscht genau an [wanted].  Neue Adressen: alle oder keine (scheitert eine, werden die in
  /// diesem Aufruf geöffneten wieder geschlossen).  [port] 0 = freien Port wählen; danach teilen
  /// sich alle Adressen den einmal gewählten.
  Future<void> setAddresses(List<InternetAddress> wanted, int port) async {
    final Set<String> keep = wanted.map((InternetAddress a) => a.address).toSet();
    for (final String gone in addresses.where((String a) => !keep.contains(a))) {
      final (ServerSocket socket, StreamSubscription<Socket> part) = _listeners.remove(gone)!;
      await part.cancel();
      await socket.close();
    }
    final List<InternetAddress> added = wanted
        .where((InternetAddress a) => !_listeners.containsKey(a.address))
        .toList();
    final List<String> opened = <String>[];
    try {
      for (final InternetAddress address in added) {
        final ServerSocket socket = await ServerSocket.bind(address, _port == 0 ? port : _port);
        _port = socket.port;
        _listeners[address.address] = (socket, socket.listen(_offer, onError: _merged.addError));
        opened.add(address.address);
      }
    } on SocketException {
      for (final String address in opened) {
        final (ServerSocket socket, StreamSubscription<Socket> part) = _listeners.remove(address)!;
        await part.cancel();
        await socket.close();
      }
      rethrow;
    }
  }

  void _offer(Socket incoming) {
    final Socket? admitted = _admit(incoming);
    if (admitted != null) {
      _merged.add(admitted);
    } else {
      incoming.destroy();
    }
  }

  @override
  Future<ServerSocket> close() async {
    await setAddresses(const <InternetAddress>[], _port);
    await _merged.close();
    return this;
  }

  @override
  StreamSubscription<Socket> listen(
    void Function(Socket socket)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      _merged.stream.listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);
}
