#!/usr/bin/env bash
# WHAT: Packt das fertige Linux-Bündel als .deb (PLAN D32).  Aufruf: tool/make_deb.sh <bündel> <version> Ergebnis: simpleshare_<version>_<arch>.deb im aktuellen Ordner.
# WHY: dpkg-shlibdeps: ermittelt die nötigen Systempakete aus den Bibliotheken selbst; eine Liste von Hand liefe bei jeder Flutter-Version auseinander.
# Bauen auf der ältesten Zielversion (Debian 12, siehe `.github/workflows/linux.yml`), sonst verlangt das Paket ein zu neues glibc.
set -euo pipefail
bundle="$(realpath "$1")"
version="$2"
root="$(cd "$(dirname "$0")/.." && pwd)"
id=com.martin27222.simpleshare
arch="$(dpkg --print-architecture)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
pkg="$work/pkg"

install -d "$pkg/DEBIAN" "$pkg/usr/lib/simpleshare" "$pkg/usr/bin" \
  "$pkg/usr/share/applications" "$pkg/usr/share/icons/hicolor/scalable/apps"
cp -a "$bundle/." "$pkg/usr/lib/simpleshare/"
ln -s ../lib/simpleshare/simpleshare "$pkg/usr/bin/simpleshare"
install -m 644 "$root/linux/packaging/$id.desktop" "$pkg/usr/share/applications/"
install -m 644 "$root/linux/packaging/$id.svg" "$pkg/usr/share/icons/hicolor/scalable/apps/"

# dpkg-shlibdeps braucht eine Quell-Beschreibung im Arbeitsordner.
mkdir -p "$work/debian"
printf 'Source: simpleshare\n\nPackage: simpleshare\nArchitecture: any\n' > "$work/debian/control"
depends="$(cd "$work" && dpkg-shlibdeps -O -l"$pkg/usr/lib/simpleshare/lib" \
  -e"$pkg/usr/lib/simpleshare/simpleshare" -e"$pkg/usr/lib/simpleshare/lib/libflutter_linux_gtk.so" \
  2>/dev/null | sed -n 's/^shlibs:Depends=//p')"
[ -n "$depends" ] || { echo "Abhängigkeiten nicht ermittelt" >&2; exit 1; }

cat > "$pkg/DEBIAN/control" <<CONTROL
Package: simpleshare
Version: $version
Architecture: $arch
Maintainer: martin27222 <215693488+martin27222@users.noreply.github.com>
Depends: $depends
Recommends: gnome-keyring, gnome-shell-extension-appindicator
Section: net
Priority: optional
Homepage: https://github.com/martin27222/simpleshare
Description: Share files and text between your own devices
 End-to-end encrypted sharing between Android profiles, macOS and Linux,
 via local network, Tailscale or your own WebDAV storage.
CONTROL

dpkg-deb --root-owner-group --build "$pkg" "simpleshare_${version}_${arch}.deb"
