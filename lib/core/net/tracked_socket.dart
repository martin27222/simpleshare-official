// WHAT: Socket-Hülle, die genau einmal meldet, wenn die Verbindung endet (PLAN D42 N7: offene Verbindungen je Absender zählen).
// WHY: Hülle: `Socket.done` endet unter `HttpServer` nicht verlässlich (gemessen: weder nach `destroy` noch nach Leerlauf); der HTTP-Server nennt die Zahl nur gesamt, nicht je Absender.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Reicht alles an [_inner] durch.  [onClosed] läuft genau einmal: beim ersten von `destroy`,
/// `close`, Ende oder Fehler des Datenstroms bzw. Abbestellen des Datenstroms.
class TrackedSocket extends Stream<Uint8List> implements Socket {
  TrackedSocket(this._inner, this._onClosed);

  final Socket _inner;
  final void Function() _onClosed;
  bool _closed = false;

  void _end() {
    if (!_closed) {
      _closed = true;
      _onClosed();
    }
  }

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    final StreamSubscription<Uint8List> inner = _inner.listen(
      onData,
      onError: (Object error, StackTrace stack) {
        if (cancelOnError ?? false) {
          _end();
        }
        switch (onError) {
          case final void Function(Object, StackTrace) both:
            both(error, stack);
          case final void Function(Object) one:
            one(error);
          case null:
            Zone.current.handleUncaughtError(error, stack);
          default:
            throw ArgumentError.value(onError, 'onError', 'unerwartete Signatur');
        }
      },
      onDone: () {
        _end();
        onDone?.call();
      },
      cancelOnError: cancelOnError,
    );
    return _TrackedSubscription(inner, _end);
  }

  @override
  void destroy() {
    _end();
    _inner.destroy();
  }

  @override
  Future<void> close() {
    _end();
    return _inner.close();
  }

  // --- unverändert durchgereicht ---

  @override
  Encoding get encoding => _inner.encoding;

  @override
  set encoding(Encoding value) => _inner.encoding = value;

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) => _inner.addError(error, stackTrace);

  @override
  Future<void> addStream(Stream<List<int>> stream) => _inner.addStream(stream);

  @override
  Future<void> get done => _inner.done;

  @override
  Future<void> flush() => _inner.flush();

  @override
  void write(Object? object) => _inner.write(object);

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _inner.writeln(object);

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  InternetAddress get remoteAddress => _inner.remoteAddress;

  @override
  int get remotePort => _inner.remotePort;

  @override
  bool setOption(SocketOption option, bool enabled) => _inner.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);
}

/// Abbestellen beendet die Verbindung ebenso (HTTP-Server bei abgelöstem Socket).
class _TrackedSubscription implements StreamSubscription<Uint8List> {
  _TrackedSubscription(this._inner, this._end);

  final StreamSubscription<Uint8List> _inner;
  final void Function() _end;

  @override
  Future<void> cancel() {
    _end();
    return _inner.cancel();
  }

  @override
  void onData(void Function(Uint8List data)? handleData) => _inner.onData(handleData);

  @override
  void onError(Function? handleError) => _inner.onError(handleError);

  @override
  void onDone(void Function()? handleDone) => _inner.onDone(() {
    _end();
    handleDone?.call();
  });

  @override
  void pause([Future<void>? resumeSignal]) => _inner.pause(resumeSignal);

  @override
  void resume() => _inner.resume();

  @override
  bool get isPaused => _inner.isPaused;

  @override
  Future<E> asFuture<E>([E? futureValue]) => _inner.asFuture<E>(futureValue);
}
