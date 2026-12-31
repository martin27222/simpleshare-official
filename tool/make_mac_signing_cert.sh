#!/usr/bin/env bash
# WHAT: Erzeugt EINMAL das Signatur-Zertifikat der macOS-App und zeigt, was als GitHub-Secret einzutragen ist.
# WHY: festes, selbst ausgestelltes Zertifikat statt „ad hoc", sonst fragt macOS nach jedem Update neu nach Schlüsselbund.
# Einzelheiten: macOS erkennt die App nach einem Update nur an gleicher Signatur wieder – sonst fragt es jedes Mal neu nach dem Zugriff auf Schlüsselbund und lokales Netz (PLAN R12). Es ersetzt KEINE Apple-Notarisierung (D16): beim ersten Start muss der Nutzer die App weiterhin von Hand erlauben. WHY nicht im Repo: wer das Zertifikat hat, kann Updates fälschen, die macOS für dieselbe App hält.
# USAGE: tool/make_mac_signing_cert.sh [Zieldatei]   (braucht nur openssl)
set -euo pipefail

out="${1:-$HOME/simpleshare-macos-signing.p12}"
if [ -e "$out" ]; then
  echo "Abbruch: $out existiert schon (ein neues Zertifikat macht die App für macOS zu einer anderen)." >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
password="$(openssl rand -hex 24)"

cat > "$work/cert.cnf" <<'CNF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = SimpleShare macOS Signing
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
CNF

# 100 Jahre gültig: ein Ablauf würde die App für macOS zu einer anderen machen.
openssl req -x509 -newkey rsa:4096 -sha256 -days 36500 -nodes -config "$work/cert.cnf" \
  -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
# WHY alte Verfahren (3DES, SHA-1) für die Verpackung: der Schlüsselbund von macOS liest die
# heutige Voreinstellung von openssl nicht.  Schutz der Datei = Passwort + sichere Ablage.
openssl pkcs12 -export -name "SimpleShare macOS Signing" -inkey "$work/key.pem" -in "$work/cert.pem" \
  -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 \
  -out "$out" -passout "pass:$password"
chmod 600 "$out"

cat <<TEXT

Zertifikat liegt in: $out
Diese Datei und das Passwort sicher aufbewahren (Passwort-Manager).

In GitHub eintragen: Repo → Settings → Secrets and variables → Actions → New repository secret

1) Name: MACOS_CERT_PASSWORD
   Wert: $password

2) Name: MACOS_CERT_BASE64
   Wert: die Ausgabe dieses Befehls:
     base64 < "$out" | tr -d '\n'
TEXT
