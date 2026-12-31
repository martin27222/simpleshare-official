#!/usr/bin/env bash
# WHAT: Signiert die gebaute macOS-App von innen nach außen: mit gehärteter Laufzeit und den Rechten aus `macos/Runner/Release.entitlements` (Sandbox).
# WHY: eigenes Skript: `flutter build macos` signiert nur „ad hoc" und ohne gehärtete Laufzeit; CI und ein lokaler Bau sollen denselben Weg gehen.
# Identität = SHA-1 des Zertifikats im Schlüsselbund (siehe tool/make_mac_signing_cert.sh). Ohne Identität: „ad hoc" (-). Dann fragt macOS nach jedem Update erneut nach dem Zugriff auf den Schlüsselbund und das lokale Netz, weil sich die Signatur je Bau ändert.
# USAGE: tool/sign_macos.sh <Pfad zur .app> [Identität]
set -euo pipefail

app="${1:?Pfad zur .app fehlt}"
identity="${2:--}"
entitlements="$(cd "$(dirname "$0")/.." && pwd)/macos/Runner/Release.entitlements"

sign() {
  codesign --force --options runtime --timestamp=none --sign "$identity" "$@"
}

# Erst Eingebettetes (tiefste Ebene zuerst), dann die App: die äußere Signatur schließt die
# inneren ein.
if [ -d "$app/Contents/Frameworks" ]; then
  find "$app/Contents/Frameworks" -depth \( -name '*.dylib' -o -name '*.framework' \) -print0 |
    while IFS= read -r -d '' item; do
      sign "$item"
    done
fi
sign --entitlements "$entitlements" "$app"

codesign --verify --deep --strict --verbose=2 "$app"
