#!/usr/bin/env bash
# WHAT: Baut `assets/browser/noble-aes.js` (AES-256-GCM für die Seite „Mit Person in der Nähe teilen", PLAN D42) aus `@noble/ciphers` – genau der von Cure53 geprüften Version 1.0.0 (Audit 09/2024).
# WHY: eigene Datei statt `crypto.subtle`: auf `http://<private IP>` fehlt WebCrypto (kein sicherer Kontext).  WHY gebündelt: CSP `'self'`, kein Modul-Lader, keine fremde Quelle.
# WHY 1.0.0 statt neuer: spätere Versionen sind schneller, aber seit dem Audit ungeprüft.
# USAGE: tool/browser_noble.sh   (braucht npm/npx mit Netz)
set -euo pipefail

VERSION=1.0.0
# Aus der npm-Registry (dist.integrity), damit ein ausgetauschtes Paket auffällt.
INTEGRITY='sha512-wH5EHOmLi0rEazphPbecAzmjd12I6/Yv/SiHdkA9LSycsQk7RuuTp7am5/o62qYr0RScE7Pc9icXGBbsr6cesA=='
ESBUILD=0.25.12

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/assets/browser/noble-aes.js"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

cd "$work"
npm pack "@noble/ciphers@$VERSION" --silent >/dev/null
tgz="noble-ciphers-$VERSION.tgz"
actual="sha512-$(openssl dgst -sha512 -binary "$tgz" | base64 -w0)"
if [ "$actual" != "$INTEGRITY" ]; then
  echo "Prüfsumme passt nicht: $actual" >&2
  exit 1
fi
tar xzf "$tgz"
printf "export { gcm } from './package/esm/aes.js';\n" > entry.mjs
bundle="$(npx --yes "esbuild@$ESBUILD" entry.mjs --bundle --format=iife --global-name=nobleAes \
  --target=es2019 --legal-comments=none)"

{
  echo "// WHAT: @noble/ciphers $VERSION (nur AES-GCM), MIT-Lizenz, (c) Paul Miller (https://paulmillr.com)."
  echo "// WHY: AES-256-GCM im Browser ohne WebCrypto (Seite läuft über http, PLAN D42)."
  echo "// Quelle: npm @noble/ciphers@$VERSION, $INTEGRITY"
  echo "// Gebündelt mit esbuild $ESBUILD durch tool/browser_noble.sh – nicht von Hand ändern."
  echo  # WHY Leerzeile: beendet den Dateikopf (cc § File Headers), die Lizenz folgt als eigener Block.
  sed 's|^|// |; s| *$||' package/LICENSE; echo  # WHY echo: LICENSE endet ohne Zeilenumbruch
  echo "$bundle"
} > "$out"
echo "geschrieben: $out"
