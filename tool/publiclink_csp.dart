// WHAT: Trägt die SHA-256-Werte von <script> und <style> in die CSP der Entschlüsselungsseite ein.
// WHY: die CSP erlaubt nur genau diesen Code (PLAN_PUBLIC_LINKS L6); nach jeder Änderung an der Seite laufen lassen: `dart run tool/publiclink_csp.dart`.  Test: test/core/publiclink/page_test.dart.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const String pagePath = 'assets/publiclink/index.html';

String inlineHash(String html, String tag) {
  final RegExpMatch? m = RegExp('<$tag>([\\s\\S]*?)</$tag>').firstMatch(html);
  if (m == null) {
    throw StateError('<$tag> fehlt');
  }
  return base64.encode(sha256.convert(utf8.encode(m.group(1)!)).bytes);
}

String withHashes(String html) => html
    .replaceFirst(
      RegExp(r"script-src 'sha256-[^']*'"),
      "script-src 'sha256-${inlineHash(html, 'script')}'",
    )
    .replaceFirst(
      RegExp(r"style-src 'sha256-[^']*'"),
      "style-src 'sha256-${inlineHash(html, 'style')}'",
    );

void main() {
  final File file = File(pagePath);
  final String html = file.readAsStringSync();
  final String updated = withHashes(html);
  file.writeAsStringSync(updated);
  stdout.writeln(updated == html ? 'unverändert' : 'CSP aktualisiert');
}
