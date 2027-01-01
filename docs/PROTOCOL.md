# SimpleShare – Protokoll v1

Gilt für alle Plattformen und alle Wege (WebDAV, Direktweg).  Änderung am Format → `v` erhöhen + neuer Server-Ordner (`/SimpleShare/v2/`) + neuer Direkt-Pfad (`/v2/`).  WHY: alte Clients lesen nie ein Format, das sie nicht kennen.
**Grundsatz (PLAN D20):** Manifest, Chunks und Empfangsbestätigung sind auf jedem Weg Byte für Byte gleich.  Der Transport schützt nichts; alles Schützenswerte ist verschlüsselt und signiert.

## 1. Server-Layout (WebDAV)
```
/SimpleShare/v1/
  group.json                         Klartext: KDF-Parameter + Code-Prüfwert
  devices/<deviceId>.bin             verschlüsselt (K_meta): DeviceRecord
  devices/moved.bin                  verschlüsselt (K_meta) + signiert: Umzugs-Hinweis (§5 „Server-Umzug“)
  presence/<deviceId>.bin            verschlüsselt (K_meta) + signiert: aktuelle Adressen des Geräts
  items/<itemId>/chunk-<i>.bin       verschlüsselt (DEK), i = 00000…
  items/<itemId>/manifest.bin        verschlüsselt (K_meta) + signiert (Sender).  Existenz = Commit
  items/<itemId>/ack-<deviceId>.bin  verschlüsselt (K_meta) + signiert (Empfänger)
  links/<linkId>.bin                 verschlüsselt (K_meta) + signiert (Ersteller): „Meine Links" (PLAN_PUBLIC_LINKS §3)
  links/<linkId>.open                leer: Link wird hochgeladen (PLAN_PUBLIC_LINKS L16)
```
IDs: 16 Zufallsbytes, hex.  Server sieht nur IDs, Größen, Zeiten – keine Namen, Inhalte oder Adressen.

## 2. Schlüssel
| Schlüssel | Herkunft | Zweck |
|---|---|---|
| Code | 7 Wörter, EFF-Large-Wordlist (7776 Wörter ≈ 12,9 Bit/Wort → ~90 Bit), normalisiert: klein, ein Leerzeichen | Vom Nutzer übertragen |
| `master` | Argon2id(Code, salt aus group.json, m=64 MiB, t=3, p=1), 32 Byte | Nie gespeichert außer Secure Storage |
| `K_meta` | HKDF-SHA256(master, info=`ss/v1/meta`) | Manifeste, DeviceRecords, ACKs, Presence |
| `K_check` | HKDF-SHA256(master, info=`ss/v1/check`) | Prüfwert in group.json |
| `K_direct` | HKDF-SHA256(master, info=`ss/v1/direct`) | Hello auf dem Direktweg (§6) |
| Geräteschlüssel | Ed25519, pro Gerät, privat nur in Secure Storage | Signaturen |
| `DEK` | 32 Zufallsbytes pro Element | Chunks |

**group.json:** `{ "v":1, "kdf":{"alg":"argon2id","m":65536,"t":3,"p":1,"salt":"<b64 16 Byte>"}, "check":"<b64 AEAD(K_check, nonce, \"ss/v1/check\")>" }`.  `check`: Klartext und AAD sind beide die Zeichenkette `ss/v1/check`.  Falscher Code → `check` lässt sich nicht entschlüsseln → klare Fehlermeldung.
KDF-Parameter aus `group.json` werden nur in festen Grenzen angenommen (`config.dart`: m 19–256 MiB, t 2–10, p 1–4).  WHY: die Datei ist Klartext auf dem Server; zu schwache Werte würden den Code erratbar machen, zu starke das Gerät lahmlegen.

**Prüfcode Gerät:** 4 Wörter aus SHA-256(publicKey): Wort k = Wordlist[u16be(Byte 2k, 2k+1) mod 7776].  WHY mod: leichte Verzerrung egal, nur zum Vergleichen.  Wird beim Bestätigen auf beiden Geräten angezeigt.

## 3. Verschlüsselung
- AEAD = AES-256-GCM, Nonce 12 Byte, Tag 16 Byte.  Gespeichert: `nonce ‖ ciphertext ‖ tag`.
- **Chunk i:** Schlüssel DEK, Nonce = 8 Nullbytes ‖ u32be(i), AAD = `ss/v1/chunk/` ‖ itemId ‖ u32be(i) ‖ u8(isLast).  WHY: DEK ist einmalig → Zähler-Nonce sicher; AAD verhindert Vertauschen/Abschneiden von Chunks.  Folge: ein Chunk hat auf jedem Weg dieselben Bytes → Wegwechsel mitten im Element möglich.  `itemId` steht in der AAD als hex-Text.  Leeres Element (`size` 0): genau ein leerer Chunk.  WHY: es gibt immer einen letzten Chunk, dessen `isLast` geprüft wird.
- **Manifest/DeviceRecord/ACK/Presence:** Schlüssel K_meta, Nonce zufällig, AAD = `ss/v1/<typ>/<id>`:
  | Datei | AAD |
  |---|---|
  | `manifest.bin` | `ss/v1/manifest/<itemId>` |
  | `devices/<deviceId>.bin` | `ss/v1/device/<deviceId>` |
  | `ack-<deviceId>.bin` | `ss/v1/ack/<itemId>/<deviceId>` |
  | `presence/<deviceId>.bin` | `ss/v1/presence/<deviceId>` |
  | `links/<linkId>.bin` | `ss/v1/link/<linkId>` |
  | `devices/moved.bin` | `ss/v1/moved` |

  WHY mit ID: eine Datei, die der Server an eine andere Stelle kopiert, lässt sich dort nicht entschlüsseln.
- **Signatur:** Ed25519 über die kanonischen Bytes (UTF-8 JSON, Schlüssel alphabetisch, ohne Leerzeichen) des Inhalts.  Hülle: `{"body":{…},"sig":"<b64>"}` → dann verschlüsselt.  Signiert sind Manifest, ACK, Presence und die Antwort auf `hello` (§6).  Der DeviceRecord ist nur verschlüsselt; ihn schützt `approvalSig` (§4).
- **Kodierung in JSON:** Zeiten = Millisekunden seit 1970 (UTC, ganze Zahl) | Bytes = base64 | IDs = hex | fehlender Wert = `null` (Feld bleibt vorhanden).

## 4. Formate (body)
**DeviceRecord:** `{id, name, platform: "android"|"macos"|"linux"|"windows", publicKey, createdAt, approvedBy, approvalSig}`
- Unbekannte `platform` (Gerät einer neueren Version) → Eintrag gilt als unlesbar, das Gerät fehlt bis zum Update in der Liste.
- `approvalSig` = Ed25519 des Geräts `approvedBy` über UTF-8(`ss/v1/approve/<id>`) ‖ publicKey (32 rohe Bytes).  Erstes Gerät der Gruppe: bestätigt sich selbst.  (PLAN D3)
**Presence:** `{deviceId, port, addrs:[{ip, kind: "lan"|"tailnet"}], updatedAt}`
- Höchstens 16 Adressen, `port` 1–65535, signiert vom Gerät selbst.  WHY Signatur: kein anderes Gruppenmitglied kann Sendungen zu sich umleiten.
- Der Leser übernimmt nur Adressen aus den erlaubten Bereichen (§6 Regel 1) und bestimmt `kind` selbst aus der Adresse.  Ein Eintrag, dessen `updatedAt` nicht neuer ist als der zuletzt übernommene, wird ignoriert.  WHY: der Server könnte einen alten, echten Eintrag erneut hinlegen.
**Manifest:** `{v, itemId, sender, recipients:[deviceId…], createdAt, kind: "file"|"text"|"link"|"image", clipboard: bool, ttlSec, batchId, name, mime, size, sha256, chunkSize, chunkCount, dek}`
- `sha256` = Klartext komplett.  WHY: signierte Gesamtprüfung; ein Gruppenmitglied mit DEK kann keine Chunks unbemerkt austauschen.
- Text/Link: immer als Chunk(s), nie im Manifest.  WHY: ein Codepfad für alle Arten.
- `ttlSec`: Abholfrist ab Commit (Zeitstempel von `manifest.bin`), Einstellung des Senders: Zwischenablage an mehrere Geräte 30–300 s, sonst (Dateien, alles an genau ein Gerät) 2 min–7 Tage (PLAN D29).  `null` = 7 Tage (ältere Versionen).  Vor dem Commit wartet ein Element ab `createdAt` höchstens: Zwischenablage `ttlSec`, sonst die Einstellung des Senders, 10 min–1 Tag, Standard 1 h (`uploadWindow`).  Empfänger kennen sie nicht und rechnen mit dem Höchstwert (`config.uploadWaitMax`).
- Grenzen (sonst gilt das Manifest als fehlerhaft): `size` ≤ 50 GB (`config.maxItemBytes`) | `chunkSize` ≤ 8 MiB | `chunkCount` = max(1, ⌈size / chunkSize⌉) und ≤ 100 000 | `recipients` nicht leer, ohne Doppelte | `name` ≤ 255 Zeichen.
- `batchId`: `null` oder gemeinsame ID mehrerer zusammen gesendeter Dateien (PLAN D30).  Nur für die Anzeige.
- `name`: Empfänger verwendet nur den letzten Pfadteil und ersetzt unzulässige Zeichen, bevor er speichert.  WHY: ein Dateiname darf nie den Speicherort bestimmen.
**Ack:** `{itemId, deviceId, receivedAt, declined?}`.  `declined: true` = **Absage**: der Empfänger hat abgebrochen und will das Element nicht; `receivedAt` = Zeit der Absage.  Fehlt das Feld, ist es eine Bestätigung.  WHY dieselbe Datei: Aufräum-Regeln und Prüfung gelten unverändert, der Empfänger ist so oder so fertig.  Ältere Versionen lesen eine Absage als Bestätigung („angekommen").
**ServerMoveNotice:** `{url, from, by, movedAt}` – neue und alte Server-Adresse (https, ohne Zugangsdaten, ≤ 2048 Zeichen), Gerät, das umgezogen ist.  Gilt nur, wenn: signiert von `by` und `by` beim Lesen vertraut (bei jedem Abgleich neu geprüft) | `from` = eigener aktueller Server (ein kopierter Hinweis gilt woanders nicht) | `url` ≠ eigener Server | `movedAt` nicht älter als der eigene Wechsel auf diesen Server minus `config.moveNoticeSkew` (Rückumzug: alter Hinweis schickt nicht wieder fort).
**SenderCancel** (nur Direktweg, §6): `{itemId, sender}`, verschlüsselt (K_meta, AAD `ss/v1/cancel/<itemId>`) + signiert (Sender).

## 5. Abläufe WebDAV
**Senden:** MKCOL `items/<id>/` → PUT alle Chunks (fortsetzbar: vorhandene Chunks per PROPFIND überspringen) → PUT `manifest.tmp` → MOVE → `manifest.bin`.  WHY MOVE: Empfänger sieht nie ein halbes Manifest.
**Abruf:** PROPFIND Depth 1 `items/` → neue itemIds → GET `manifest.bin` → **Manifest-Prüfung**:
1. Entschlüsseln (K_meta) ok
2. `itemId` im Manifest = Ordnername; `sender` ist vertrautes Gerät, Signatur gültig
3. eigenes Gerät in `recipients`
4. itemId nicht in lokaler „gesehen"-Liste (Replay-Schutz, 14 Tage)
5. `ttlSec` nicht abgelaufen (Serverzeit, s. u.)
6. `createdAt` gegen die eigene Uhr: nicht älter als Warten + Frist (höchstens 7 Tage, `signedLifetime`) + 24 h, nicht mehr als 24 h in der Zukunft.  WHY: den Datei-Zeitstempel setzt der Server; ohne diese Prüfung könnte er ein altes Element erneut einspielen, sobald es aus der „gesehen"-Liste gefallen ist.  24 h Toleranz, weil Geräteuhren falsch gehen können; 7 Tage + 24 h < 14 Tage.
Fehlschlag 1–2 → verwerfen + Log (kein Download).
Ein Chunk, der sich nicht entschlüsseln lässt, zu groß ist oder nicht zur Prüfsumme passt → Element verwerfen, in „gesehen" eintragen, nie bestätigen.
**Erneut ansehen:** Ein fremdes Element wird neu gelesen (PROPFIND seines Ordners), wenn sich der Zeitstempel des Ordners geändert hat, spätestens alle 5 min, und bei jedem Abruf, solange es noch kein Manifest hat und jünger als 10 min ist.  Eigene gesendete Elemente: bei jedem Abruf (Bestätigungen).  WHY: je Element kostet das eine Anfrage; der Ordner-Zeitstempel allein ist zu grob (Sekundenauflösung).  Dann PLAN D11/D12 → Chunks laden → SHA-256 vergleichen → ACK schreiben.
**Geräte:** PROPFIND `devices/` bei jedem Abruf.  Vertraut ist ein Gerät, wenn es lokal bestätigt wurde oder sein `approvalSig` von einem vertrauten Gerät stammt.  Unbekannter DeviceRecord ohne gültige Bestätigung → Benachrichtigung „zulassen?".  Zugelassen → dieses Gerät trägt `approvedBy` + `approvalSig` ein.  Abgelehnt → lokal gesperrt (nie erneut fragen).  Neues Gerät zeigt beim Beitritt die vorgefundene Geräteliste zur Kontrolle und vertraut ihr danach.
**Aufräumen (jedes Gerät, idempotent):**
| Wer | Wann | Was |
|---|---|---|
| Empfänger, direkt nach eigenem ACK | ACK aller `recipients` vorhanden | DELETE alle `chunk-*` |
| Sender | sieht ACK aller `recipients` | DELETE `items/<id>/` |
| Jedes Gerät, bei jedem Abruf | alle ACKs vorhanden und jüngstes ACK älter 60 min | DELETE `items/<id>/` |
| Jedes Gerät, bei jedem Abruf | `ttlSec` abgelaufen ODER `manifest.bin` älter 7 Tage ODER kein Manifest und Ordner älter 24 h (abgebrochener Upload) | DELETE `items/<id>/` |

**Direkt empfangen, auf WebDAV gesehen:** Liegt ein Element auf dem Server, das dieses Gerät schon vollständig hat (direkt empfangen), und fehlt dort die eigene Bestätigung → nur `ack-<deviceId>.bin` schreiben, nichts laden.  WHY: die Antwort auf `commit` (§6) kann verloren gehen; der Sender lädt dann hoch und wartet auf die Bestätigung.
**Abbrechen (Nutzer tippt „X"):**
- Sender: sendet nicht weiter (laufende Übertragung endet vor dem nächsten Chunk), löscht `items/<id>/`, Verlauf „abgebrochen".  Server nicht erreichbar und das Element liegt dort vielleicht fertig (als fertig vermerkt oder klein genug für WebDAV; die Antwort auf das MOVE kann verloren sein) → warten, bis das Löschen geht.  Vorher Bestätigungen prüfen: hat es einer bekommen, bleibt es „angekommen".  Offenen Empfängern mit direktem Weg meldet der Sender den Abbruch zusätzlich direkt (§6), einmal je Lauf.
- Empfänger eines verschwundenen, unfertigen Elements: vor Fristende (ab `createdAt`, mit 30 s Abstand) → „vom Absender abgebrochen" (+ „gesehen"), sonst „Frist" (nicht „gesehen": darf später erneut kommen).  WHY: vor Fristende löscht nur der Absender den Ordner.  Nur direkt begonnen (lag evtl. nie auf dem Server) → „Frist".
- Empfänger: löscht seine Daten, trägt das Element in „gesehen" ein, legt eine Absage (`ack-<deviceId>.bin` mit `declined`) ab, Verlauf „abgebrochen".  Den Eintrag behält er bis Fristende + 24 h, um auch auf dem Direktweg absagen zu können.
- Sender mit geprüfter Absage: dieser Empfänger ist fertig (kein Senden mehr an ihn).  Sind alle fertig: mindestens eine Bestätigung → „angekommen", sonst „vom Empfänger abgebrochen".
**Server-Umzug (PLAN D41):** Umziehendes Gerät (zugelassen, eigene Outbox leer): trägt der alte Server selbst einen gültigen Hinweis → Abbruch („folgen statt umziehen"); `items/` auf dem alten nicht leer → Abbruch → MKCOL der Ordner auf dem neuen → `group.json` per `If-None-Match: *` (liegt dort schon eine, muss ihr Prüfwert zum eigenen Schlüssel passen) → `devices/moved.bin` auf dem neuen löschen (Rückumzug) → `devices/*.bin` (nur Geräte-IDs), `presence/*.bin`, `links/*` spiegeln (kopieren; was nur auf dem neuen liegt, löschen) → jede Datei zurücklesen und mit den geschriebenen Bytes vergleichen → Outbox und `items/` erneut prüfen → zuletzt `devices/moved.bin` auf den alten.  Wiederholbar.  Andere Geräte: `moved.bin` steht in der Liste von `devices/` (keine zusätzliche Anfrage) → GET bei geändertem Merkmal → Hinweis anzeigen → Login eingeben → letzter Abruf vom alten → `group.json` auf dem neuen muss zum eigenen Schlüssel passen → eigenen `devices/<id>.bin` und `presence/<id>.bin` mitnehmen → wechseln.  Nicht kopiert: `items/`.
**WebDAV nicht erreichbar:** Der Abruf entfällt; Direkt-Sendungen laufen trotzdem (§6).  Der Lauf meldet weiter „Netz fehlt".

Alter = `getlastmodified` gegen den `Date`-Header der Server-Antwort.  WHY Serverzeit: Uhren der Geräte können abweichen.

## 6. Direktweg (WLAN, Tailnet)
Der Empfänger betreibt einen HTTP-Server (TCP).  Port: zuletzt benutzter, sonst 3 feste Ports ab Standard (`config.dart`, `lib/core/direct/ports.dart`), erst danach ein beliebiger freier; steht im Presence-Eintrag.  WHY feste Ersatz-Ports: Profile auf einem Handy teilen sich Adresse und Ports.  Kein TLS, kein UDP (PLAN D20, D21).  Nur IPv4.
```
POST /v1/hello                      Anfrage:  AEAD(K_direct, AAD "ss/v1/hello",    {from, to, nonceC, port})
                                    Antwort:  AEAD(K_direct, AAD "ss/v1/hello-ok", {"body":{from, to, nonceC, session},"sig"})
PUT  /v1/items/<itemId>/manifest    Körper = manifest.bin                 → 204
GET  /v1/items/<itemId>             Antwort: {"chunks":[i, …]} = vorhandene Chunk-Nummern (Fortsetzen)  → 200
PUT  /v1/items/<itemId>/chunk-<i>   Körper = chunk-<i>.bin, i fünfstellig → 204
POST /v1/items/<itemId>/commit      Antwort = ack-<deviceId>.bin          → 200
DELETE /v1/items/<itemId>           Körper = SenderCancel (§4)            → 204
```
Alle Aufrufe nach `hello` tragen den Kopf `X-SS-Session`.  `nonceC`, `session`: je 16 Zufallsbytes.  Anfragen mit Körper nennen ihre Länge (`Content-Length`); kein Chunked-Encoding, keine Query.  `GET` und `commit` haben keinen Körper.
- `hello`: `from` = Anfragender, `to` = Angesprochener, `port` = eigener Empfangs-Port des Anfragenden oder `null` (empfängt gerade nicht direkt; für „Bescheid sagen", §7).  Anfrage ≤ 1 KiB.
- `hello-ok`: `from` = Antwortender, `to` = Anfragender, `nonceC` aus der Anfrage; signiert vom Antwortenden.
- **410** auf Manifest oder Chunk = Empfänger hat abgesagt; Körper = seine Absage (§4, geprüft wie eine Bestätigung).  Der Sender schickt diesem Empfänger das Element auf keinem Weg mehr.
- **Abbrechen (Sender):** vor dem nächsten Chunk `DELETE` mit signiertem `SenderCancel`.  Der Server prüft Session, Manifest dieser Session und Signatur (Regel 3–4), verwirft seinen Teil, trägt „gesehen" ein → Verlauf „vom Absender abgebrochen".  Falsch → trennen.  WHY signiert: die Session reist im Klartext; ein Mitleser darf stören, aber nicht absagen.  Auch außerhalb einer Übertragung (neue Session; Manifest dann aus dem Eingang); nichts da → 204.  Kommt der Abbruch nicht an, verwirft der Empfänger seinen Teil nach 24 h selbst.
- **409** = „da, aber dieses Element nehme ich nicht direkt" (Regel 4) → der Sender nimmt für dieses Element und diesen Empfänger WebDAV.  Jeder andere Fehler → nächster Weg (PLAN D19).  Sind alle direkten Wege zu diesem Empfänger in diesem Lauf gescheitert: bis zu 3 Runden (Pausen `config.directRetryPauses`, 1 s/2 s/3 s), je Runde die gescheiterten Wege per `hello` neu prüfen und dann wieder WLAN → Tailnet; erst danach WebDAV.  WHY: der Direktweg setzt beim letzten Chunk fort, WebDAV beginnt bei 0.  **Wechsel nach oben:** läuft eine Übertragung über Tailnet oder WebDAV, prüft der Sender alle `config.routeUpgradeCheck` (5 s) bekannte, gerade nicht erreichbare Wege per `hello`; liegt jetzt ein Weg vorn (Tailnet → WLAN) bzw. erreicht der Direktweg alle offenen Empfänger (WebDAV-Upload), hält er an der nächsten Chunk-Grenze ohne Abbruch an (`DirectSwitched`, Empfänger behält seinen Teil) und macht dort weiter.  Hochgeladene Chunks bleiben liegen (Fortsetzen, sonst Aufräumen).

**Regeln Server (PLAN D26):**
1. Verbindung von nicht-privater Adresse (weder 10/8, 172.16/12, 192.168/16, 100.64/10 noch 169.254/16; jede IPv6-Adresse) → sofort trennen, bevor ein Byte gelesen wird.
2. `hello` lässt sich nicht entschlüsseln, `to` ≠ eigene ID oder `from` nicht vertraut → trennen ohne HTTP-Antwort.  Ebenso jeder unbekannte Pfad oder Aufruf.  WHY: ein Fremder erfährt nicht einmal, welche App hier läuft.
3. Aufruf ohne gültige Session → trennen.  Session gilt 10 min ohne Aktivität und nur für die Adresse des `hello`.
4. Manifest zuerst: Manifest-Prüfung wie §5, zusätzlich `sender` = `from` der Session; die Vertrauensliste wird dabei neu gelesen.  Angenommen wird direkt nur, was dieses Gerät auch über WebDAV sofort laden würde (PLAN D9, D11, D12 – dieselbe Regel, `incomingVerdict`); sonst 409.  WHY: der Direktweg darf die Regel „Alle → nur im Vordergrund" nicht umgehen.  Erst nach einem angenommenen Manifest gelten Stand, Chunks und `commit`; vorher → trennen, Session beenden.
5. Chunk: nur Nummern < `chunkCount`, Länge genau wie vom Manifest vorgegeben (Klartextlänge + 28); AEAD wird sofort geprüft.  Fehler → Chunk verwerfen, Session beenden, trennen.  Das Element bleibt offen und wird **nicht** als „gesehen" eingetragen.  WHY: wer nur die Session mitgelesen hat, könnte sonst die Zustellung auch über WebDAV verhindern; so stört er nur diesen Weg, gute Chunks bleiben.
6. `commit`: SHA-256 über alles prüfen → ACK als Antwort → weiter wie Empfang über WebDAV (PLAN D11/D12).  Falsche Prüfsumme → verwerfen + „gesehen" (wie §5).  Unvollständig → 409.  `commit` ist wiederholbar: für ein schon empfangenes Element (auch nach dem Speichern) kommt dieselbe Bestätigung erneut.
7. Grenzen in `config.dart`: gleichzeitige Verbindungen (16), Sessions gesamt (32) und je Gerät + Adresse (4), Fehlversuche je Adresse (10 in 10 min → Adresse bis zum Ablauf gesperrt), Wartezeit ohne Daten (30 s).  Voll → die älteste Session ohne angenommenes Manifest weicht zuerst.  Ein `hello` mit gültigem Gruppenschlüssel an ein anderes Gerät zählt nicht als Fehlversuch (der Scan fragt jede Adresse nach jedem Gerät); ebenso keines von einer gemerkten Adresse eines bekannten Geräts oder Freundes (PROTOCOL_FREUNDE §3).

**Regeln Client:** nur private Adressen ansprechen, nie über einen Proxy, keine Weiterleitungen.  `hello-ok` entschlüsseln, `sig` gegen den Schlüssel von `from` prüfen, `to` und `nonceC` vergleichen.  Erst dann gilt das Gerät unter dieser Adresse als erreichbar.  WHY: ein Gruppenmitglied kann sich nicht als anderes Gerät ausgeben; alte Antworten lassen sich nicht wiederverwenden.  Die Bestätigung aus `commit` wird wie eine von WebDAV geprüft (Signatur des Empfängers, itemId).

**Mitleser im Netz sieht:** Adressen, Port, Größen, Zeiten, itemId, Session.  Mit der Session kann er nur Müll einschleusen; der fällt in Regel 5 auf (Störung, kein Datenverlust, kein Mitlesen).  Ein mitgeschnittenes `hello` kann er wiederholen; die Antwort kann er nicht lesen (Regel 7 begrenzt die Folgen).

**Bekannte Grenzen des Schutzes** (bewusst hingenommen; der Direktweg ist nie der einzige Weg):
- Wer im selben Netz ist, kann den Direktweg stören (alle Verbindungsplätze belegen, Verbindungen kappen).  Folge: Zustellung über WebDAV, kein Datenverlust.
- 100.64/10 nutzen auch Mobilfunknetze (PLAN R11).  Der Port wird an Mobilfunk-Schnittstellen nicht gebunden (Erlaubt-Liste, PLAN D26); bliebe die Erkennung fehlerhaft, käme man von dort bis Regel 2, nicht weiter.
- Fremdes WLAN (Café, Hotel) ist eine erlaubte Schnittstelle: andere Gäste erreichen den Port, kommen aber nur bis Regel 2.  Im Hintergrund ist der Port dort nur bei Stufe „Immer“ offen (PLAN D27); „In vertrauten WLANs“ ist keine Sicherheitsgrenze, geschützt wird über die Schlüssel (Regel 2–5).
- Geräte der eigenen Gruppe gelten als vertrauenswürdig: ein Gerät der Gruppe kann einem anderen den Speicher füllen (wie über WebDAV, Grenze je Element: Einstellung PLAN D8).

**Wegwahl (PLAN D19):** je Empfänger LAN → Tailnet → WebDAV, entschieden in `decide` mit dem Stand zu Beginn des Schritts.  Ein direkter Weg zählt nur, wenn sein letztes `hello` höchstens 2 min alt ist.  Die Größengrenze im getakteten Netz (PLAN D9, einstellbar; darüber Rückfrage) gilt für Tailnet und WebDAV, nicht für LAN.
**Wegwechsel:** Bricht der Direktweg ab, sendet der Sender dasselbe Element (gleiche itemId, gleiche Bytes) über den nächsten Weg.  Der Empfänger behält direkt erhaltene Chunks (24 h) und lädt über WebDAV nur die fehlenden.  Doppelte Zustellung fängt die „gesehen"-Liste ab.
**Gemischte Wege bei mehreren Empfängern:** Direkt gesendet wird nur vor dem Upload.  Upload auf WebDAV nur, wenn mindestens ein Empfänger nicht direkt erreicht wurde.  Direkt erhaltene ACKs legt der Sender dann vor dem Manifest auf WebDAV ab, damit die Aufräum-Regeln greifen und der Empfänger nichts doppelt lädt.

## 7. Finden (PLAN D22, D23)
Ergebnis je Gerät: Liste `{ip, kind, geprüftAm, ok}`, nur im Arbeitsspeicher.  Eine Adresse gilt nur nach erfolgreichem `hello` als erreichbar, und nur 2 min lang.  Ein gescheiterter Sendeversuch nimmt sie sofort heraus.
| Methode | Ablauf |
|---|---|
| Bekannte Adressen | `hello` an feste Adressen, Tailnet-Adresse und die letzten 5 LAN-Adressen des Geräts |
| Adressbuch | Jedes Gerät mit laufendem Direktempfang schreibt `presence/<deviceId>.bin`, wenn sich Adressen oder Port geändert haben (höchstens alle 5 min).  Andere lesen es beim Finden (höchstens alle 30 s, nur geänderte Einträge), nicht bei jedem Abruf.  WHY: der ruhige Abruf bleibt bei zwei Anfragen |
| Bescheid sagen | Bekommt ein Gerät eine neue Adresse, sendet es `hello` an die bekannten Adressen aller anderen.  Das `hello` nennt den eigenen Port.  Der Angesprochene prüft Absender-Adresse + Port mit eigenem `hello` und merkt sie sich erst danach (übersprungen nur, wenn genau dieser Weg – Adresse UND Port – frisch bestätigt ist).  Beispiel: Handy kommt ins Heim-WLAN → meldet sich beim Mac → Mac kennt die neue Handy-Adresse ohne Scan |
| Scan | Nur für Geräte ohne frischen LAN-Weg, höchstens einmal je Minute: erst TCP-Verbindung, bei offenem Port `hello`, an alle 254 Adressen des eigenen /24-Netzes und der /24-Netze der letzten 5 LAN-Adressen; Ports = zuletzt bekannter Port je Gerät, dazu die 3 festen Ports.  Endet, sobald alle gefunden sind.  Nur 10/8, 172.16/12, 192.168/16 – nie Tailnet, link-lokal oder öffentliche Adressen.  Parallelität und Timeout in `config.dart` |

IPv6: noch nicht umgesetzt (kein Senden, kein Empfangen, kein Scan).

## 8. Lokaler Zustand (pro Gerät)
Secure Storage: `master`, Ed25519-Privatschlüssel, deviceId, WebDAV-Adresse + Benutzer + App-Passwort, Zeitpunkt des letzten Server-Wechsels (`serverSince`, PLAN D41).  Getrennt: Freundesliste mit Schlüssel je Freund (`friends`, `PROTOCOL_FREUNDE.md` §2).  Getrennt davon das Link-Konto (`linkAccount`); fehlt es (Einrichtung, Stand vor D41), legt der Start es einmal als Kopie des Gruppen-Kontos an.
App-Daten: `outbox/<id>/` (Quelldatei + `meta.json` + Fortschritt + direkt erhaltene `ack-<deviceId>.bin`), `inbox/<id>/` (`state.json` + `data`), `seen.json` (je Element: gesehen am, empfangen am oder verworfen), `trusted_devices.json`, `addresses.json` (je Gerät: Port, feste Adressen, Tailnet, letzte 5 LAN, je Adresse Zeitpunkt der letzten Bestätigung, Stand des Adressbuch-Eintrags; dazu der eigene zuletzt veröffentlichte Eintrag), `history.json` (50).  Schreiben immer atomar (tmp + rename).

## 9. Freunde
Kopplung und Freundesliste: `docs/PROTOCOL_FREUNDE.md`.  WHY eigene Datei: diese hier ist schon über 20 KB.
