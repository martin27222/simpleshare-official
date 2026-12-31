#!/usr/bin/env python3
# WHAT: Erzeugt alle App-Symbole aus EINER Form (zwei Pfeile hin und her, schwarz auf weiß).
# WHY: schwarz auf weiß, Strichstärke wie das GrapheneOS-Uhr-Symbol: Stil der GrapheneOS-App-Symbole (Wunsch des Nutzers).  WHY ein Skript: Android-Vektor, macOS-PNGs und Android-PNGs bleiben deckungsgleich.
# WHY Chromium: rendert SVG exakt; ImageMagick allein braucht dafür rsvg.
# USAGE: CHROME=<Chromium/Chrome-Programm> python3 tool/icon/make_icons.py  (dazu ImageMagick `convert`).

import os
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]

# Zeichenfläche 108×108 = Android-Adaptive-Icon; der Launcher zeigt den Kreis Ø 72 um die Mitte.
# WHY eigene Form statt SF Symbol: Apple verbietet SF Symbols in App-Symbolen.
# WHY 4.75: GrapheneOS-Uhr gemessen, Ring ≈ 6,6 % des Symbol-Durchmessers (Ø 72 → 4,75).
STROKE = 4.75
# WHY ohne Kreis um die Pfeile (Wunsch des Nutzers); Pfeile dafür größer (Breite 40 von Ø 72).
HALF = 20  # halbe Pfeillänge
HEAD = 9  # Länge der Spitze
GAP = 10  # Abstand jedes Pfeils von der Mitte
ARROWS = (
    f'M{54 - HALF},{54 - GAP}H{54 + HALF}'
    f'M{54 + HALF - HEAD},{54 - GAP - HEAD}L{54 + HALF},{54 - GAP}L{54 + HALF - HEAD},{54 - GAP + HEAD}'
    f'M{54 + HALF},{54 + GAP}H{54 - HALF}'
    f'M{54 - HALF + HEAD},{54 + GAP - HEAD}L{54 - HALF},{54 + GAP}L{54 - HALF + HEAD},{54 + GAP + HEAD}'
)

FG = '#000000'
BG = '#FFFFFF'


def svg_glyph() -> str:
    return (
        f'<path d="{ARROWS}" fill="none" stroke="{FG}" stroke-width="{STROKE}" '
        'stroke-linecap="round" stroke-linejoin="round"/>'
    )


def svg_mac() -> str:
    # macOS-Raster: Fläche 824/1024 mit Rand 100, Eckenradius ≈ 185 (Apple-Vorlage).
    # Glyph-Bereich 108 → auf die Fläche skaliert (Kreis füllt ≈ 60 %).
    scale = 824 / 108 * 1.2
    shift = 512 - 54 * scale
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">'
        f'<rect x="100" y="100" width="824" height="824" rx="185" fill="{BG}"/>'
        f'<g transform="translate({shift:.2f},{shift:.2f}) scale({scale:.4f})">{svg_glyph()}</g>'
        '</svg>'
    )


def android_vector() -> str:
    def path(d: str, extra: str = '') -> str:
        return (
            f'    <path\n        android:pathData="{d}"\n'
            f'        android:strokeColor="{FG}"\n        android:strokeWidth="{STROKE}"{extra} />\n'
        )

    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<!-- Erzeugt von tool/icon/make_icons.py – nicht von Hand ändern. -->\n'
        '<vector xmlns:android="http://schemas.android.com/apk/res/android"\n'
        '    android:width="108dp"\n    android:height="108dp"\n'
        '    android:viewportWidth="108"\n    android:viewportHeight="108">\n'
        + path(
            ARROWS,
            '\n        android:strokeLineCap="round"\n        android:strokeLineJoin="round"',
        )
        + '</vector>\n'
    )


ADAPTIVE = (
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<!-- Erzeugt von tool/icon/make_icons.py.  monochrome: Android 13+ „Designfarben". -->\n'
    '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
    '    <background android:drawable="@color/ic_launcher_background" />\n'
    '    <foreground android:drawable="@drawable/ic_launcher_foreground" />\n'
    '    <monochrome android:drawable="@drawable/ic_launcher_foreground" />\n'
    '</adaptive-icon>\n'
)

COLOR = (
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<!-- Erzeugt von tool/icon/make_icons.py. -->\n'
    f'<resources>\n    <color name="ic_launcher_background">{BG}</color>\n</resources>\n'
)


def render_master(svg: str, target: pathlib.Path) -> None:
    chrome = os.environ.get('CHROME') or exit('CHROME fehlt: Pfad zu Chromium/Chrome setzen')
    with tempfile.TemporaryDirectory() as tmp:
        page = pathlib.Path(tmp) / 'icon.html'
        page.write_text(f'<html><body style="margin:0">{svg}</body></html>')
        subprocess.run(
            [chrome, '--headless', '--no-sandbox', '--hide-scrollbars',
             '--default-background-color=00000000', '--window-size=1024,1024',
             f'--screenshot={target}', page.as_uri()],
            check=True,
            capture_output=True,
        )


def resize(master: pathlib.Path, size: int, target: pathlib.Path) -> None:
    subprocess.run(['convert', str(master), '-resize', f'{size}x{size}', f'PNG32:{target}'], check=True)


def main() -> None:
    res = ROOT / 'android/app/src/main/res'
    (res / 'drawable/ic_launcher_foreground.xml').write_text(android_vector())
    (res / 'mipmap-anydpi-v26').mkdir(exist_ok=True)
    (res / 'mipmap-anydpi-v26/ic_launcher.xml').write_text(ADAPTIVE)
    (res / 'values/ic_launcher_background.xml').write_text(COLOR)
    svg = svg_mac()
    (ROOT / 'tool/icon/icon.svg').write_text(svg)
    # Linux: SVG direkt (Paket, Leiste); Name = App-Kennung (`linux/CMakeLists.txt`).
    (ROOT / 'linux/packaging/com.martin27222.simpleshare.svg').write_text(svg)
    with tempfile.TemporaryDirectory() as tmp:
        master = pathlib.Path(tmp) / 'master.png'
        render_master(svg, master)
        # WHY PNGs trotz Adaptive-Icon: Flutter-Vorlage liefert sie; so zeigt jede Stelle dasselbe.
        sizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192}
        for folder, size in sizes.items():
            resize(master, size, res / f'mipmap-{folder}/ic_launcher.png')
        mac = ROOT / 'macos/Runner/Assets.xcassets/AppIcon.appiconset'
        for size in (16, 32, 64, 128, 256, 512, 1024):
            resize(master, size, mac / f'app_icon_{size}.png')

if __name__ == '__main__':
    main()
