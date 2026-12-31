// WHAT: Oberfläche der Seite „Mit Person in der Nähe teilen" (PLAN D42); Format und Anfragen: wire.js.
// WHY: nur textContent, nie innerHTML – Dateinamen und Text stammen von Fremden.
// Spricht nur mit dem eigenen Ursprung (CSP).
'use strict';

const TEXTS = {
  de: {
    title: 'An SimpleShare senden', titleSend: 'Von SimpleShare laden',
    name: 'Dein Name (freiwillig)', files: 'Dateien wählen', text: 'Text (freiwillig)',
    send: 'Senden', waiting: 'Warte auf Bestätigung am anderen Gerät …',
    uploading: 'Wird gesendet …', done: 'Fertig. Diese Seite kann geschlossen werden.',
    declined: 'Abgelehnt.',
    failed: 'Fehlgeschlagen. Beide im selben WLAN?  Link im Browser öffnen, nicht im Messenger.  Dann den QR-Code erneut scannen.',
    badLink: 'Link unvollständig. QR-Code erneut scannen oder Link vollständig kopieren.',
    empty: 'Dateien oder Text wählen.', tooMany: 'Zu viele Dateien.', tooBig: 'Zu groß.',
    copy: 'Text kopieren', copied: 'Kopiert.', all: 'Alle laden', loading: 'Wird geladen …',
    save: 'Sichern: ', loaded: 'Geladen. Falls nichts gespeichert wurde: auf „Sichern“ tippen.',
    hintSend: 'iPhone: Dateien landen in „Dateien → Downloads“; Fotos dort über Teilen → „Bild sichern“.',
  },
  en: {
    title: 'Send to SimpleShare', titleSend: 'Download from SimpleShare',
    name: 'Name (optional)', files: 'Choose files', text: 'Text (optional)',
    send: 'Send', waiting: 'Waiting for confirmation on the other device …',
    uploading: 'Sending …', done: 'Done. This page can be closed.',
    declined: 'Declined.',
    failed: 'Failed. Both on the same Wi-Fi?  Open the link in a browser, not in a messenger.  Then scan the QR code again.',
    badLink: 'Link incomplete. Scan the QR code again or copy the whole link.',
    empty: 'Choose files or text.', tooMany: 'Too many files.', tooBig: 'Too large.',
    copy: 'Copy text', copied: 'Copied.', all: 'Download all', loading: 'Downloading …',
    save: 'Save: ', loaded: 'Downloaded. If nothing was saved: tap "Save".',
    hintSend: 'iPhone: files go to "Files → Downloads"; save photos from there via Share → "Save Image".',
  },
};
const lang = (navigator.language || 'en').toLowerCase().startsWith('de') ? 'de' : 'en';
const t = TEXTS[lang];
document.documentElement.lang = lang;

const app = document.getElementById('app');
const Wire = globalThis.SimpleShareWire;

function el(tag, props, children) {
  const node = document.createElement(tag);
  Object.assign(node, props || {});
  (children || []).forEach((c) => node.append(c));
  return node;
}

function status(text, error) {
  const p = el('p', { id: 'status', className: error ? 'error' : '' }, [text]);
  const old = document.getElementById('status');
  if (old) old.replaceWith(p); else app.append(p);
}

function size(n) {
  const units = ['B', 'KB', 'MB', 'GB'];
  let i = 0;
  while (n >= 1000 && i < units.length - 1) { n /= 1000; i++; }
  return (i === 0 ? n : n.toFixed(1)) + ' ' + units[i];
}

// WHY 3 min: länger als jede Frist des Servers (Rückfrage 2 min, Chunk bei Mindesttempo ca. 2 min);
// eine tote Verbindung endet so als Netzfehler und wird wiederholt, statt ewig zu hängen.
const REQUEST_TIMEOUT_MS = 180000;

// WHY XMLHttpRequest: nur damit zeigt der Browser den Fortschritt beim Hochladen.
function request(method, path, body, onUpload) {
  return new Promise((resolve, reject) => {
    const r = new XMLHttpRequest();
    r.open(method, path);
    r.responseType = 'arraybuffer';
    r.timeout = REQUEST_TIMEOUT_MS;
    r.addEventListener('timeout', () => reject(new Error('timeout')));
    if (onUpload) r.upload.addEventListener('progress', (e) => onUpload(e.loaded));
    r.addEventListener('load', () => resolve({ status: r.status, body: new Uint8Array(r.response || new ArrayBuffer(0)) }));
    r.addEventListener('error', () => reject(new Error('network')));
    r.addEventListener('abort', () => reject(new Error('abort')));
    r.send(body);
  });
}

function receivePage(session, info) {
  const name = el('input', { type: 'text', id: 'name', maxLength: 40, autocomplete: 'name' });
  const files = el('input', { type: 'file', id: 'files', multiple: true, className: 'hidden' });
  const pick = el('button', { type: 'button', className: 'big' }, [t.files]);
  const chosenList = el('p', { className: 'hint' });
  const text = el('textarea', { id: 'text' });
  const bar = el('progress', { max: 1, value: 0, className: 'hidden' });
  const button = el('button', { type: 'button' }, [t.send]);
  pick.addEventListener('click', () => files.click());
  files.addEventListener('change', () => {
    chosenList.textContent = Array.from(files.files || []).map((f) => f.name).join(', ');
  });
  app.replaceChildren(
    el('h1', {}, [t.title]),
    pick, files, chosenList,
    el('label', { htmlFor: 'text' }, [t.text]), text,
    el('label', { htmlFor: 'name' }, [t.name]), name,
    button, bar,
  );
  button.addEventListener('click', async () => {
    const chosen = Array.from(files.files || []);
    const total = chosen.reduce((sum, f) => sum + f.size, 0);
    const words = text.value;
    if (chosen.length === 0 && words.length === 0) return status(t.empty, true);
    if (chosen.length > info.maxFiles) return status(t.tooMany, true);
    if (total > info.maxBytes || new TextEncoder().encode(words).length > info.maxTextBytes) {
      return status(t.tooBig, true);
    }
    button.disabled = true;
    pick.disabled = true;
    status(t.waiting);
    try {
      const answer = await session.announce({
        sender: name.value,
        text: words,
        files: chosen.map((f) => ({ name: f.name, size: f.size })),
      });
      if (answer === 'declined') return status(t.declined, true);
      status(t.uploading);
      bar.classList.remove('hidden');
      let sent = 0;
      for (let i = 0; i < chosen.length; i++) {
        await session.upload(i, chosen[i], chosen[i].size, info.chunkBytes,
          (n) => { bar.value = total ? (sent + n) / total : 1; });
        sent += chosen[i].size;
      }
      bar.value = 1;
      status(t.done);
    } catch (e) {
      status(t.failed, true);
    }
  });
}

function sendPage(session, info) {
  const saved = new Map();
  const bar = el('progress', { max: 1, value: 0, className: 'hidden' });
  let busy = false;
  let reported = false;

  async function finishIfAll() {
    if (reported || saved.size < info.files.length) return;
    reported = true;
    // WHY Fehler ohne Meldung: die Dateien liegen schon beim Nutzer; die App schließt dann nach
    // Leerlauf statt sofort.
    try { await session.done(); } catch (e) { /* siehe WHY */ }
  }

  function offer(index, row) {
    const f = info.files[index];
    const link = el('a', { className: 'file', href: saved.get(index), download: f.name }, [t.save + f.name]);
    row.replaceWith(link);
    link.click();
  }

  async function load(index, row) {
    if (busy || saved.has(index)) return;
    busy = true;
    const f = info.files[index];
    bar.value = 0;
    bar.classList.remove('hidden');
    status(t.loading);
    try {
      const parts = await session.download(index, f.size, info.chunkBytes,
        (n) => { bar.value = f.size ? n / f.size : 1; });
      saved.set(index, URL.createObjectURL(new Blob(parts, { type: 'application/octet-stream' })));
      offer(index, row);
      status(t.loaded);
    } catch (e) {
      status(t.failed, true);
      throw e;
    } finally {
      busy = false;
    }
  }

  const parts = [el('h1', {}, [t.titleSend])];
  const rows = info.files.map((f, i) => {
    const row = el('button', { type: 'button', className: 'file' }, [f.name + ' (' + size(f.size) + ')']);
    row.addEventListener('click', () => load(i, row).then(finishIfAll, () => {}));
    return row;
  });
  if (info.files.length > 1) {
    const all = el('button', { type: 'button', className: 'big' }, [t.all]);
    all.addEventListener('click', async () => {
      all.disabled = true;
      try {
        for (let i = 0; i < rows.length; i++) await load(i, rows[i]);
        await finishIfAll();
      } catch (e) {
        all.disabled = false;
      }
    });
    parts.push(all);
  }
  parts.push(...rows, bar);
  if (info.files.length > 0) parts.push(el('p', { className: 'hint' }, [t.hintSend]));
  if (info.text) {
    const area = el('textarea', { readOnly: true, value: info.text });
    const copy = el('button', { type: 'button' }, [t.copy]);
    // WHY execCommand: die Zwischenablage-API gibt es nur auf HTTPS-Seiten.
    copy.addEventListener('click', () => {
      area.select();
      if (document.execCommand('copy')) status(t.copied);
    });
    parts.push(area, copy);
  }
  app.replaceChildren(...parts);
  finishIfAll();
}

async function start() {
  const keyText = location.hash.slice(1);
  // WHY sofort: der Schlüssel soll nicht im Verlauf, in Lesezeichen oder beim Teilen der Seite landen.
  history.replaceState(null, '', location.pathname);
  let session;
  try {
    session = Wire.session(Wire.parseToken(location.pathname), Wire.parseKey(keyText), request);
  } catch (e) {
    return status(t.badLink, true);
  }
  try {
    const info = await session.info();
    if (info.mode === 'send') sendPage(session, info); else receivePage(session, info);
  } catch (e) {
    status(t.failed, true);
  }
}

start();
