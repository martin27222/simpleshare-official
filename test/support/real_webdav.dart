// WHAT: Startet wsgidav (echter WebDAV-Server, Python) als Unterprozess für Integrationstests.
// WHY: PLAN P1a verlangt einen Test gegen einen echten Server, nicht nur gegen den eigenen Nachbau.  Installation: `pip install wsgidav cheroot`.  Fehlt das Programm, werden diese Tests übersprungen.

import 'dart:async';
import 'dart:io';

class RealWebDav {
  RealWebDav._(this._process, this._dir, this.baseUrl);

  static const String user = 'user';
  static const String password = 'pass';

  final Process _process;
  final Directory _dir;
  final Uri baseUrl;

  /// `null`, wenn wsgidav nicht installiert ist.
  static Future<String?> findExecutable() async {
    try {
      final ProcessResult result = await Process.run('wsgidav', <String>['--version']);
      return result.exitCode == 0 ? 'wsgidav' : null;
    } on ProcessException {
      return null;
    }
  }

  static Future<RealWebDav> start() async {
    final Directory dir = await Directory.systemTemp.createTemp('simpleshare_dav_');
    final Directory root = await Directory('${dir.path}/root').create();
    final ServerSocket probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final int port = probe.port;
    await probe.close();
    final File config = File('${dir.path}/wsgidav.yaml');
    await config.writeAsString('''
host: 127.0.0.1
port: $port
provider_mapping:
  "/": "${root.path}"
http_authenticator:
  domain_controller: null
  accept_basic: true
  accept_digest: false
  default_to_digest: false
simple_dc:
  user_mapping:
    "*":
      "$user":
        password: "$password"
verbose: 1
''');
    final Process process = await Process.start('wsgidav', <String>['-c', config.path]);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    final RealWebDav server = RealWebDav._(process, dir, Uri.parse('http://127.0.0.1:$port/'));
    await server._waitUntilReady(port);
    return server;
  }

  Future<void> _waitUntilReady(int port) async {
    for (int attempt = 0; attempt < 100; attempt++) {
      try {
        final Socket socket = await Socket.connect(InternetAddress.loopbackIPv4, port);
        socket.destroy();
        return;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    await close();
    throw StateError('wsgidav ist nicht gestartet');
  }

  Future<void> close() async {
    _process.kill();
    await _process.exitCode;
    await _dir.delete(recursive: true);
  }
}
