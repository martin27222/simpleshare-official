// WHAT: Format und Anfragen der Seite „Mit Person in der Nähe teilen" (PLAN D42 N6): Gegenstück zu `lib/core/browser/browser_wire.dart` und `browser_server.dart` – jede Änderung dort gleich.
// WHY: ohne DOM: Node führt genau diese Datei im Test gegen den echten Server aus (`test/core/browser/page_e2e_test.dart`).  Braucht `nobleAes` (noble-aes.js).
'use strict';
(function () {
  const PREFIX = 'ssb/v1';
  const NONCE = 12;
  const TAG = 16;
  const RETRIES = 3;
  // WHY Pause: nach einem Aussetzer braucht das WLAN Sekunden; sofort erneut scheitert meist auch.
  const RETRY_PAUSE_MS = [1000, 3000];
  const encoder = new TextEncoder();
  const decoder = new TextDecoder('utf-8', { fatal: true });

  class WireError extends Error {
    constructor(kind, detail) {
      super(kind + (detail === undefined ? '' : ': ' + detail));
      this.kind = kind;
    }
  }

  /** Schlüssel aus dem Link-Fragment: Base64url ohne `=`, 32 Byte. */
  function parseKey(text) {
    if (!/^[A-Za-z0-9_-]{43}$/.test(text || '')) throw new WireError('key');
    const b64 = text.replace(/-/g, '+').replace(/_/g, '/') + '=';
    const raw = atob(b64);
    const key = new Uint8Array(raw.length);
    for (let i = 0; i < raw.length; i++) key[i] = raw.charCodeAt(i);
    if (key.length !== 32) throw new WireError('key');
    return key;
  }

  /** Token = erster Pfadteil, 32 Hex-Zeichen. */
  function parseToken(pathname) {
    const m = /^\/([0-9a-f]{32})\/$/.exec(pathname || '');
    if (!m) throw new WireError('key');
    return m[1];
  }

  function chunkCount(size, chunkBytes) {
    return size === 0 ? 1 : Math.ceil(size / chunkBytes);
  }

  function chunkLength(size, chunkBytes, index) {
    const count = chunkCount(size, chunkBytes);
    if (!Number.isSafeInteger(index) || index < 0 || index >= count) throw new WireError('index');
    return index < count - 1 ? chunkBytes : size - chunkBytes * (count - 1);
  }

  function aad(token, dir, op, file, chunk, last) {
    return encoder.encode([PREFIX, token, dir, op, file, chunk, last ? 1 : 0].join('|'));
  }

  function seal(key, extra, plain) {
    const nonce = crypto.getRandomValues(new Uint8Array(NONCE));
    const sealed = nobleAes.gcm(key, nonce, extra).encrypt(plain);
    const out = new Uint8Array(NONCE + sealed.length);
    out.set(nonce, 0);
    out.set(sealed, NONCE);
    return out;
  }

  function open(key, extra, sealed) {
    if (!(sealed instanceof Uint8Array) || sealed.length < NONCE + TAG) throw new WireError('auth');
    try {
      return nobleAes.gcm(key, sealed.subarray(0, NONCE), extra).decrypt(sealed.subarray(NONCE));
    } catch (e) {
      throw new WireError('auth');
    }
  }

  function isInt(v, min, max) { return Number.isSafeInteger(v) && v >= min && v <= max; }

  function checkInfo(info) {
    const ok = info && typeof info === 'object' && isInt(info.chunkBytes, 1024, 64 * 1024 * 1024) &&
      (info.mode === 'receive'
        ? isInt(info.maxBytes, 0, Number.MAX_SAFE_INTEGER) && isInt(info.maxFiles, 1, 100000) &&
          isInt(info.maxTextBytes, 0, 1 << 30)
        : info.mode === 'send' && Array.isArray(info.files) &&
          info.files.every((f) => f && typeof f.name === 'string' && isInt(f.size, 0, Number.MAX_SAFE_INTEGER)) &&
          (info.text === null || typeof info.text === 'string'));
    if (!ok) throw new WireError('format');
    return info;
  }

  /**
   * Eine Sitzung.  [request](method, path, body, onUpload) → Promise<{status, body: Uint8Array}>;
   * wirft bei Netzfehler.  WHY austauschbar: im Browser XMLHttpRequest (Fortschritt beim
   * Hochladen), im Test `fetch` von Node.  [sleep](ms) → Promise; nur der Test ersetzt sie.
   */
  function session(token, key, request, sleep) {
    const pause = sleep || ((ms) => new Promise((done) => setTimeout(done, ms)));
    const slot = (dir, op, file, chunk, last) => aad(token, dir, op, file || 0, chunk || 0, last !== false);

    // WHY wiederholen: ein kurzer WLAN-Aussetzer soll nicht die ganze Übertragung kosten; der
    // Server nimmt jeden Chunk trotzdem genau einmal an.
    // WHY Ankündigung nur einmal: sie wartet auf die Rückfrage; ein zweiter Versuch fände die
    // Sitzung schon belegt.
    async function send(method, path, body, onUpload, tries) {
      let last;
      for (let attempt = 0; attempt < (tries || RETRIES); attempt++) {
        if (attempt > 0) await pause(RETRY_PAUSE_MS[Math.min(attempt, RETRY_PAUSE_MS.length) - 1]);
        try {
          return await request(method, path, body, onUpload);
        } catch (e) {
          last = e;
        }
      }
      throw new WireError('network', last && last.message);
    }

    function expect(reply, status) {
      if (reply.status !== status) throw new WireError('status', reply.status);
      return reply;
    }

    async function info() {
      const reply = expect(await send('POST', 'info', seal(key, slot('up', 'info'), new Uint8Array(0))), 200);
      const plain = open(key, slot('down', 'info'), reply.body);
      return checkInfo(JSON.parse(decoder.decode(plain)));
    }

    /** → 'accepted' | 'declined'. */
    async function announce(json) {
      const body = seal(key, slot('up', 'announce'), encoder.encode(JSON.stringify(json)));
      const reply = await send('POST', 'announce', body, undefined, 1);
      if (reply.status === 204) return 'accepted';
      if (reply.status === 403) return 'declined';
      throw new WireError('status', reply.status);
    }

    /** Lädt [blob] (hat `slice`) als Datei [index] hoch.  [onProgress](bytes dieser Datei). */
    async function upload(index, blob, size, chunkBytes, onProgress) {
      const count = chunkCount(size, chunkBytes);
      for (let c = 0; c < count; c++) {
        const start = c * chunkBytes;
        const length = chunkLength(size, chunkBytes, c);
        const plain = new Uint8Array(await blob.slice(start, start + length).arrayBuffer());
        if (plain.length !== length) throw new WireError('read');
        const body = seal(key, slot('up', 'file', index, c, c === count - 1), plain);
        expect(await send('PUT', 'file/' + index + '/' + c, body,
          (n) => onProgress(start + Math.min(length, Math.max(0, n - NONCE)))), 204);
        onProgress(start + length);
      }
    }

    /** Lädt Datei [index] und gibt ihre Teile (Uint8Array) zurück. */
    async function download(index, size, chunkBytes, onProgress) {
      const count = chunkCount(size, chunkBytes);
      const parts = [];
      let got = 0;
      for (let c = 0; c < count; c++) {
        const last = c === count - 1;
        const reply = expect(await send('POST', 'get/' + index + '/' + c,
          seal(key, slot('up', 'get', index, c, last), new Uint8Array(0))), 200);
        const plain = open(key, slot('down', 'file', index, c, last), reply.body);
        if (plain.length !== chunkLength(size, chunkBytes, c)) throw new WireError('format');
        parts.push(plain);
        got += plain.length;
        onProgress(got);
      }
      return parts;
    }

    /** Meldet der App: alles entschlüsselt (beendet die Sitzung dort). */
    async function done() {
      expect(await send('POST', 'done', seal(key, slot('up', 'done'), new Uint8Array(0))), 204);
    }

    return { info, announce, upload, download, done };
  }

  globalThis.SimpleShareWire = {
    WireError, parseKey, parseToken, chunkCount, chunkLength, aad, seal, open, session,
  };
})();
