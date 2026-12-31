#!/usr/bin/env bash
# WHAT: Prüflauf der Linux-App ohne Bildschirm: eigener Sitzungs-Bus, entsperrter Schlüsselbund, Xvfb.
# WHY: dieselbe Umgebung in CI und lokal (Container); am Desktop genügt `flutter test integration_test/linux_smoke_test.dart -d linux`.
# Braucht: xvfb dbus-x11 gnome-keyring (apt), dazu die Baupakete aus README_build.md.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p "$HOME/Downloads" "${XDG_CONFIG_HOME:-$HOME/.config}"
dirs="${XDG_CONFIG_HOME:-$HOME/.config}/user-dirs.dirs"
grep -q XDG_DOWNLOAD_DIR "$dirs" 2>/dev/null || echo 'XDG_DOWNLOAD_DIR="$HOME/Downloads"' >>"$dirs"

# Nur Testdaten im Schlüsselbund; das Passwort schützt nichts Echtes.
dbus-run-session -- bash -c '
  echo -n smoke | gnome-keyring-daemon --unlock --components=secrets >/dev/null
  xvfb-run -a flutter test integration_test/linux_smoke_test.dart -d linux "$@"
' _ "$@"
