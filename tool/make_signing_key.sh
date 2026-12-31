#!/usr/bin/env bash
# WHAT: Erzeugt EINMAL den Signatur-Schlüssel der Android-App und zeigt, was als GitHub-Secret einzutragen ist.
# WHY: ein fester Schlüssel: Android nimmt ein Update nur an, wenn es gleich signiert ist wie die installierte App.  WHY nicht im Repo: wer den Schlüssel hat, kann Updates fälschen.
# USAGE: tool/make_signing_key.sh [Zieldatei]   (braucht nur openssl)
set -euo pipefail

out="${1:-$HOME/simpleshare-signing.p12}"
if [ -e "$out" ]; then
  echo "Abbruch: $out existiert schon (ein neuer Schlüssel würde Updates der installierten App verhindern)." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
password="$(openssl rand -hex 24)"

# 100 Jahre gültig: Android verlangt für Updates denselben Schlüssel, ein Ablauf wäre eine Sackgasse.
openssl req -x509 -newkey rsa:4096 -sha256 -days 36500 -nodes \
  -subj "/CN=SimpleShare" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
openssl pkcs12 -export -name simpleshare -inkey "$work/key.pem" -in "$work/cert.pem" \
  -out "$out" -passout "pass:$password"
chmod 600 "$out"

cat <<TEXT

Schlüssel liegt in: $out
Diese Datei und das Passwort sicher aufbewahren (Passwort-Manager).  Geht beides verloren,
lässt sich die installierte App nicht mehr aktualisieren (nur neu installieren + neu einrichten).

In GitHub eintragen: Repo → Settings → Secrets and variables → Actions → New repository secret

1) Name: ANDROID_KEYSTORE_PASSWORD
   Wert: $password

2) Name: ANDROID_KEYSTORE_BASE64
   Wert: der Inhalt der Zwischenablage bzw. die Ausgabe dieses Befehls:
     base64 < "$out" | tr -d '\n'
TEXT
