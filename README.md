# SimpleShare


**SimpleShare schickt Dateien, Text, Links und die Zwischenablage zwischen eigenen Geräten: Android (auch zwischen GrapheneOS-Profilen), macOS, Linux und Windows.  Immer Ende-zu-Ende-verschlüsselt, und es kommt immer an: im WLAN direkt, unterwegs über VPN, sonst über den eigenen verschlüsselten Speicher.**

| Android | macOS | Linux | Windows |
|---|---|---|---|
| **Beta** | **Beta** | **Alpha** (neu, wenig im Alltag erprobt) | **Alpha** (neu, noch ungetestet) |

**Fehler gefunden?**  Bitte [hier melden](https://github.com/martin27222/simpleshare-official/issues), am besten mit Debug-Log: Einstellungen → Fehler → Debug-Log einschalten (läuft 24 h), Fehler nachstellen, Log teilen.  Das Log enthält keine Namen, Inhalte oder Schlüssel; Adressen und Pfade sind geschwärzt.


## Installieren

| | Android 12+ | macOS (Apple Silicon) | Linux x86_64 (Debian 12/13, GNOME) | Windows 10/11 x64 |
|---|---|---|---|---|
| **Obtainium** (empfohlen, Updates automatisch) | [In Obtainium hinzufügen](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.martin27222.simpleshare%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fmartin27222%2Fsimpleshare-official%22%2C%22author%22%3A%22martin27222%22%2C%22name%22%3A%22SimpleShare%22%2C%22additionalSettings%22%3A%22%7B%5C%22apkFilterRegEx%5C%22%3A%5C%22SimpleShare%5B.%5Dapk%24%5C%22%2C%5C%22allowedSigningCertHashes%5C%22%3A%5C%2241%3AC1%3A1E%3A09%3A81%3A44%3A55%3A40%3A3B%3ABF%3A86%3A27%3AE6%3AC6%3A1E%3A84%3AB9%3A23%3ADD%3A27%3A4B%3A26%3ABD%3A7D%3ADB%3A93%3A85%3A91%3AD4%3A43%3A20%3A27%5C%22%7D%22%7D) | – | – | – |
| **Direkt** (neueste Version) | [SimpleShare.apk](https://github.com/martin27222/simpleshare-official/releases/latest/download/SimpleShare.apk) | [SimpleShare.dmg](https://github.com/martin27222/simpleshare-official/releases/latest/download/SimpleShare.dmg) | [simpleshare.deb](https://github.com/martin27222/simpleshare-official/releases/latest/download/simpleshare.deb) | [SimpleShare-windows.zip](https://github.com/martin27222/simpleshare-official/releases/latest/download/SimpleShare-windows.zip) |
| **QR-Code für Obtainium** (am PC öffnen, mit dem Handy scannen) | [QR-Code zeigen](art/install/qr_obtainium.svg) | | | |

- **macOS:** Beim ersten Start Rechtsklick → „Öffnen“ (App ist nicht von Apple beglaubigt).
- **Linux:** `sudo apt install ./simpleshare.deb`.  Symbol in der Leiste braucht unter GNOME die Erweiterung „AppIndicator“.
- **Windows:** ZIP entpacken, `SimpleShare\SimpleShare.exe` starten.  Beim ersten Start warnt Windows (App nicht signiert): „Weitere Informationen“ → „Trotzdem ausführen“.  Danach fragt die Windows-Firewall: „Private Netzwerke“ zulassen, sonst kommt im WLAN nichts direkt an (Freunde: gar nichts).

Der Obtainium-Link enthält den Schlüssel-Hash: Obtainium installiert nur ein APK mit genau diesem Schlüssel, auch beim ersten Mal.

**Echtheit von Hand prüfen** (Android) mit [AppVerifier](https://github.com/soupslurpr/AppVerifier): Text unten kopieren und an AppVerifier teilen.

```
com.martin27222.simpleshare
41:C1:1E:09:81:44:55:40:3B:BF:86:27:E6:C6:1E:84:B9:23:DD:27:4B:26:BD:7D:DB:93:85:91:D4:43:20:27
```

Prüfsummen (SHA-256) jeder Datei stehen im jeweiligen Release.


## Warum SimpleShare?

| | SimpleShare | LocalSend | KDE Connect |
|---|---|---|---|
| Im selben WLAN | ✓ | ✓ | ✓ |
| Unterwegs, ohne Einrichten je Gerät | ✓ findet die Geräte von selbst und merkt sich den letzten Weg | – (IP von Hand, z. B. über VPN) | – (IP von Hand, z. B. über VPN) |
| Empfänger ist aus: kommt später trotzdem an | ✓ | – | – |
| Weg fällt aus: ein anderer übernimmt | ✓ | – | teilweise (WLAN → Bluetooth, Beta) |
| Verschlüsselt, Gegenstelle geprüft | ✓ auf jedem Weg | HTTPS; Gegenstelle nur bei Favoriten geprüft | ✓ im WLAN (nach Kopplung); Bluetooth nur Funk-Verschlüsselung |

Stand 31.12.2026 (LocalSend 1.19.2, KDE Connect Android 1.37.9), geprüft im Quellcode der Projekte.  Korrekturen gern per Issue.


## So funktioniert es

| | Sendeweg | Wann |
|---|---|---|
| **1.** | **WLAN direkt** | beide Geräte im selben WLAN – am schnellsten |
| **2.** | **VPN direkt** (Standard: Tailscale) | unterwegs, falls installiert |
| **3.** | **Eigener WebDAV-Speicher** (z. B. Fastmail Files) | wenn 1 und 2 nicht gehen, oder der Empfänger aus ist |

**Klappt ein Weg nicht oder bricht er mitten im Senden ab, nimmt SimpleShare automatisch den nächsten.  Die Sendung kommt also immer an.**

**Wozu der WebDAV-Speicher?**  Er ist das gemeinsame, verschlüsselte Postfach der eigenen Geräte:
- **Kommt immer an:** Ist der Empfänger aus oder unerreichbar, wartet die Sendung dort und kommt an, sobald er wieder online ist.
- **Geräte finden sich sofort:** Die Adresse eines Geräts ändert sich oft (anderes WLAN, neuer Router, Handy wieder im Heimnetz).  Jedes Gerät hinterlegt seine aktuelle Adresse verschlüsselt im Speicher.  Die anderen lesen sie dort und wissen sofort, wo sie es direkt erreichen – ohne erst das ganze Netz absuchen zu müssen.
- **Geräteliste mit Türsteher:** Die Liste der eigenen Geräte liegt dort, von den Geräten unterschrieben.  Ein neues Gerät kommt nur hinein, wenn ein vorhandenes Gerät es bestätigt.  Wer nur den Speicher kennt (z. B. ein Angreifer mit dem WebDAV-Passwort), kann kein Gerät einschleusen und nichts mitlesen.
- Der Speicher sieht nur verschlüsselte Daten.  Er muss nicht vertrauenswürdig sein.


## Funktionen

**1. Zwischenablage senden** – Text oder Link mit einem Tipp an alle eigenen Geräte (Android: Schnelleinstellung; Linux: Tastenkürzel).

**2. Dateien senden** – über das Teilen-Menü, per Drag & Drop oder „Öffnen mit“ (Windows: Drag & Drop oder Leistensymbol).  Ein Tipp auf das Gerät, fertig.

**3. Kommt immer an** – kein gemeinsames WLAN → über VPN.  Auch kein VPN aktiv → über den eigenen Speicher.  Alles automatisch.

**4. Mit Person in der Nähe teilen, über deren Browser** (Android) – die andere Person braucht keine App: QR-Code scannen, Datei laden.

**5. Mit Freunden teilen, die die App auch haben** – ohne Konto: einmal im selben WLAN koppeln, 4 Prüfwörter vergleichen.  Der Freund bleibt gespeichert, bis man ihn entfernt: immer, wenn beide im selben WLAN sind, lässt sich etwas schicken, auch von den anderen eigenen Geräten.

**6. Link für andere** (experimentell) – verschlüsselter Download-Link für Leute ohne App.  Braucht WebDAV und eine Website auf demselben Konto; vermutlich nur mit Fastmail Files.

Deutsch und Englisch.


## Sicherheit & Privatsphäre

Sicherheit und Privatsphäre kommen zuerst, von Anfang an eingebaut.

- **Nur die eigenen Geräte können lesen.**  Alles wird verschlüsselt, bevor es das Gerät verlässt; Speicher, Netz und Router sehen nur Zeichensalat.  (Gruppenschlüssel aus einem 7-Wort-Code, ca. 90 Bit, Argon2id → HKDF; AES-256-GCM)
- **Niemand kann sich als eines der Geräte ausgeben.**  Jede Sendung ist unterschrieben.  (Ed25519 je Gerät)
- **Neue Geräte nur mit Zustimmung.**  Ein vorhandenes Gerät muss sie bestätigen (Prüfcode vergleichen).
- **Fremde bekommen keine Antwort.**  Die App antwortet im Netz nur den eigenen Geräten und nur in privaten Netzen.  (Offener Port nur auf erlaubten Schnittstellen, stumm gegenüber Fremden)
- **Standort-Recht nur für den WLAN-Namen** (Android, macOS, Windows; optional).  Das System verrät den Namen des WLANs nur Apps mit Standort-Recht.  SimpleShare braucht ihn nur für „im Hintergrund nur in vertrauten WLANs empfangen“ und liest nie einen Ort.
- **Kein eigener Server, kein Konto bei SimpleShare, kein Tracking.**
- Details: [`docs/PROTOCOL.md`](docs/PROTOCOL.md).  Sicherheitslücke gefunden?  Bitte vertraulich über [GitHub Security Advisories](https://github.com/martin27222/simpleshare-official/security/advisories/new).


## Einrichten

1. Erstes Gerät: „Zwischen eigenen Geräten“ → WebDAV-Adresse und App-Passwort eingeben → 7-Wort-Code notieren.
2. Weitere Geräte: gleicher WebDAV-Zugang, Code eingeben, auf dem ersten Gerät bestätigen.
3. Nur mit Personen in der Nähe: „Nur mit Freunden in der Nähe“, kein Konto nötig.


## Grenzen

- Linux: kein Autostart, Updates nur per neuem `.deb`; Zwischenablage unter Wayland nur mit Fenster im Vordergrund.
- macOS: nicht im App Store.
- Windows: Alpha, noch ungetestet; ZIP ohne Installer (kein Autostart, Updates nur per neuem ZIP), keine Bilder in der Zwischenablage.
- iOS: nicht unterstützt.


## Lizenz

Apache-2.0 ([LICENSE](LICENSE)).  Enthält die EFF-Wortliste (CC BY 3.0 US), siehe [NOTICE](NOTICE).

<br>

---

---

# English

**SimpleShare sends files, text, links and the clipboard between your own devices: Android (also between GrapheneOS profiles), macOS, Linux and Windows.  Always end-to-end encrypted, and it always arrives: directly on Wi-Fi, over VPN when away, otherwise through your own encrypted storage.**

| Android | macOS | Linux | Windows |
|---|---|---|---|
| **Beta** | **Beta** | **Alpha** (new, little real-world use) | **Alpha** (new, untested) |

**Found a bug?**  Please [report it here](https://github.com/martin27222/simpleshare-official/issues), ideally with a debug log: Settings → Errors → enable debug log (runs 24 h), reproduce, share the log.  The log contains no names, content or keys; addresses and paths are redacted.

## Install
Same links as above: [Obtainium](https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/%7B%22id%22%3A%22com.martin27222.simpleshare%22%2C%22url%22%3A%22https%3A%2F%2Fgithub.com%2Fmartin27222%2Fsimpleshare-official%22%2C%22author%22%3A%22martin27222%22%2C%22name%22%3A%22SimpleShare%22%2C%22additionalSettings%22%3A%22%7B%5C%22apkFilterRegEx%5C%22%3A%5C%22SimpleShare%5B.%5Dapk%24%5C%22%2C%5C%22allowedSigningCertHashes%5C%22%3A%5C%2241%3AC1%3A1E%3A09%3A81%3A44%3A55%3A40%3A3B%3ABF%3A86%3A27%3AE6%3AC6%3A1E%3A84%3AB9%3A23%3ADD%3A27%3A4B%3A26%3ABD%3A7D%3ADB%3A93%3A85%3A91%3AD4%3A43%3A20%3A27%5C%22%7D%22%7D) · [SimpleShare.apk](https://github.com/martin27222/simpleshare-official/releases/latest/download/SimpleShare.apk) · [SimpleShare.dmg](https://github.com/martin27222/simpleshare-official/releases/latest/download/SimpleShare.dmg) · [simpleshare.deb](https://github.com/martin27222/simpleshare-official/releases/latest/download/simpleshare.deb) · [SimpleShare-windows.zip](https://github.com/martin27222/simpleshare-official/releases/latest/download/SimpleShare-windows.zip) · [QR code for Obtainium](art/install/qr_obtainium.svg).  macOS: first start via right-click → Open.  Windows: unzip, start `SimpleShare\SimpleShare.exe`; on the first start Windows warns (app not signed): "More info" → "Run anyway"; then allow "Private networks" in the firewall prompt, otherwise nothing arrives directly on Wi-Fi (friends: nothing at all).  Verify the APK with AppVerifier (block above).

## Why SimpleShare?
| | SimpleShare | LocalSend | KDE Connect |
|---|---|---|---|
| Same Wi-Fi | ✓ | ✓ | ✓ |
| Away from home, no per-device setup | ✓ finds devices by itself and remembers the last route | – (manual IP, e.g. over VPN) | – (manual IP, e.g. over VPN) |
| Receiver is off: still arrives later | ✓ | – | – |
| Route fails: another takes over | ✓ | – | partly (Wi-Fi → Bluetooth, beta) |
| Encrypted, peer verified | ✓ on every route | HTTPS; peer verified for favorites only | ✓ on Wi-Fi (after pairing); Bluetooth radio encryption only |

As of 2026-12-31 (LocalSend 1.19.2, KDE Connect Android 1.37.9), checked in the projects' source code.  Corrections welcome via issue.

## How it works
| | Route | When |
|---|---|---|
| **1.** | **Wi-Fi direct** | both devices on the same Wi-Fi – fastest |
| **2.** | **VPN direct** (default: Tailscale) | away from home, if installed |
| **3.** | **Your own WebDAV storage** (e.g. Fastmail Files) | if 1 and 2 fail, or the receiver is off |

**If a route fails or breaks mid-transfer, SimpleShare automatically takes the next one.  So it always arrives.**

**Why WebDAV storage?**  It is the shared, encrypted mailbox of your devices:
- **Always arrives:** if the receiver is off, the item waits there and arrives once it is back online.
- **Devices find each other instantly:** a device's address changes often (other Wi-Fi, new router).  Each device stores its current address there, encrypted; the others read it and know at once where to reach it directly, without scanning the network.
- **Device list with a bouncer:** the list of your devices lives there, signed by your devices.  A new device only gets in when an existing one confirms it.  Someone who only has the storage (e.g. an attacker with the WebDAV password) can neither add a device nor read anything.
- The storage only sees encrypted data and does not need to be trusted.

## Features
1. **Send clipboard** to all your devices with one tap (Android: Quick Settings tile; Linux: keyboard shortcut).
2. **Send files** via share menu, drag & drop or "Open with" (Windows: drag & drop or tray icon).
3. **Always arrives:** no shared Wi-Fi → VPN.  No active VPN either → your own storage.  All automatic.
4. **Share with a person nearby via their browser** (Android), no app needed on their side.
5. **Share with friends who have the app:** no account; pair once on the same Wi-Fi by comparing 4 words.  The friend stays saved until removed: whenever you are on the same Wi-Fi, you can send, also from your other devices.
6. **Link for others** (experimental): encrypted download link; needs WebDAV plus a website on the same account, probably Fastmail Files only.

## Security & privacy
Security and privacy first, by design.
- **Only your devices can read.**  Everything is encrypted before it leaves the device.  (Group key from a 7-word code, ~90 bit, Argon2id → HKDF; AES-256-GCM)
- **Nobody can pose as one of your devices.**  Every item is signed.  (Ed25519 per device)
- **New devices only with consent:** confirmed on an existing device.
- **Strangers get no reply:** the app answers only your own devices, only on private networks.
- **Location permission only for the Wi-Fi name** (Android, macOS, Windows; optional).  The system reveals the Wi-Fi name only to apps with location permission.  SimpleShare needs it only for "receive in background only on trusted Wi-Fi" and never reads a location.
- **No SimpleShare server, no account, no tracking.**
- Details: [`docs/PROTOCOL.md`](docs/PROTOCOL.md).  Vulnerability?  Report privately via [GitHub Security Advisories](https://github.com/martin27222/simpleshare-official/security/advisories/new).

## Limitations
Linux: no autostart, updates by new `.deb` only, clipboard under Wayland only with the window in front.  macOS: not in the App Store.  Windows: alpha, untested yet; ZIP without installer (no autostart, updates by new ZIP only), no images in the clipboard.  iOS: not supported.

## License
Apache-2.0.  Includes the EFF Large Wordlist (CC BY 3.0 US), see `NOTICE`.
