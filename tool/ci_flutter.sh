#!/usr/bin/env bash
# WHAT: Holt Flutter <version> nach <ordner> (Werkzeug-Ordner des Runners), falls dort noch keins liegt.
# WHY: eigene Datei: android.yml und macos.yml teilen den Ordner auf dem eigenen Mac.
# WHY über einen Zwischenordner: ein abgebrochener Klon hinterließ sonst einen halben Ordner, an dem jeder weitere `git clone` scheiterte („already exists", gemessen 2026-12-16).
set -euo pipefail

dir="${1:?Ordner fehlt}"
version="${2:?Version fehlt}"

if [ -x "$dir/bin/flutter" ]; then
  exit 0
fi
rm -rf "$dir" "$dir.tmp"
git clone --depth 1 --branch "$version" https://github.com/flutter/flutter.git "$dir.tmp"
mv "$dir.tmp" "$dir"
