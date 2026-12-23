// INFO: vault key (32 random bytes, never sent) ─ HKDF "auth" → bearer token, HKDF "enc" → AES-256-GCM key.
//       One round: GET (If-None-Match) → decrypt + merge (last write wins) → PUT the full snapshot with
//       If-Match / If-None-Match: * when this device knows more; 412 → start over.
//       Removing a device rotates the vault key: the old location then holds a forward ("NRF1") with the
//       new key wrapped for every remaining device (ECDH P-256 + HKDF + AES-GCM, see wrapKey()).

import * as db from './db.js';

const MAGIC = [0x4e, 0x52, 0x53, 0x31];         // "NRS1" vault snapshot
const MAGIC_FORWARD = [0x4e, 0x52, 0x46, 0x31]; // "NRF1" forward to a new vault key
const FLAG_GZIP = 1;
const AAD = new TextEncoder().encode('newsreader-sync-v1');
const AAD_FORWARD = new TextEncoder().encode('newsreader-sync-v1 forward');
const ECDH = { name: 'ECDH', namedCurve: 'P-256' };
const MAX_ROUNDS = 5;
const PRUNE_AFTER_MS = 180 * 864e5;
const PRUNE_TRIAGED_MS = 30 * 864e5;   // dismissed / reset-to-new items
const MAINTAIN_EVERY_MS = 864e5;
const UPLOAD_DELAY_MS = 20000;
const MAX_PLAIN_BYTES = 32 << 20;
const TOO_LARGE_TARGET = 800_000;
// INFO: servers before X-Sync-Max-Bytes all used this limit
const DEFAULT_MAX_BYTES = 1_000_000;
const NEARLY_FULL = 0.75;
const DEVICE_TOUCH_MS = 3600e3;
const DEVICE_NAME_MAX = 60;
const DEVICE_IDLE_MS = 365 * 864e5;
// INFO: unsorted posts of this age travel with the sync data, so a device that missed them (the source only lists
//       its newest posts) still shows them in the Inbox; = the Inbox window of a new feed (INITIAL_WINDOW_MS)
const CARRY_MS = 14 * 864e5;
const CARRY_MAX = 1000;

export class Sync extends EventTarget {
  constructor() {
    super();
    this.status = { state: 'local', pending: 0, lastSync: null, message: '', code: '', size: null };
    this.running = null;
    this.again = false;
    this.debounce = null;
    this.keys = null;
    this.leaving = false;
    // INFO: local changes wait UPLOAD_DELAY_MS, but leave with the page
    const flush = () => this.flush();
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'hidden') flush(); });
    window.addEventListener('pagehide', flush);
  }

  async init() {
    await this.maintain().catch(() => {});
    this.status.lastSync = await db.kvGet('lastSync', null);
    this.status.size = await db.kvGet('syncSize', null);
    await this.refreshPending();
    this.emitStatus(await db.kvGet('vaultKey') ? 'idle' : 'local');
  }

  async refreshPending() {
    this.status.pending = await db.count('outbox');
  }

  emitStatus(state, message = '', code = '') {
    this.status.state = state;
    this.status.message = message;
    this.status.code = code;
    this.dispatchEvent(new CustomEvent('status', { detail: { ...this.status } }));
  }

  schedule(delay = UPLOAD_DELAY_MS) {
    clearTimeout(this.debounce);
    this.refreshPending().then(() => this.emitStatus(this.status.state));
    this.debounce = setTimeout(() => this.run(), delay);
  }

  flush() {
    if (this.debounce) this.run();
  }

  // INFO: local housekeeping, at most daily: the same pruning as a sync round; without a vault the outbox
  //       markers are dropped too (joinVault() marks everything again)
  async maintain({ force = false } = {}) {
    const now = Date.now();
    if (!force && now - await db.kvGet('lastMaintain', 0) < MAINTAIN_EVERY_MS) return;
    await db.prune((r) => prunable(r, now));
    if (!await db.kvGet('vaultKey')) await db.outboxClear();
    await db.kvSet('lastMaintain', now);
  }

  // INFO: concurrent calls are coalesced into one follow-up run; a pending scheduled upload is included
  run() {
    clearTimeout(this.debounce);
    this.debounce = null;
    if (this.running) {
      this.again = true;
      return this.running;
    }
    this.running = this.runOnce().finally(() => {
      this.running = null;
      if (this.again) {
        this.again = false;
        this.run();
      }
    });
    return this.running;
  }

  async runOnce() {
    const key = await db.kvGet('vaultKey');
    await this.refreshPending();
    if (!key) return this.emitStatus('local');
    if (!cryptoAvailable()) return this.emitStatus('error', 'Sync needs HTTPS (or localhost) for encryption.', 'https');
    if (!navigator.onLine) return this.emitStatus('offline');

    this.emitStatus('syncing');
    try {
      const endpoint = await syncEndpoint();
      const changed = [];
      let done = false;
      for (let round = 0; round < MAX_ROUNDS && !done; round++) {
        done = await this.round(endpoint, await this.deriveKeys(await db.kvGet('vaultKey')), changed);
        if (done === 'removed') break;
        if (done === 'forwarded') done = false;
      }
      if (!done) throw Object.assign(new Error('Too many concurrent changes – will retry.'), { code: 'conflict' });
      if (done === 'removed' || (!this.leaving && await this.ownDeviceRemoved())) {
        const stale = !(await db.kvGet('deviceId'));
        await this.leaveVault({ announce: false });
        this.dispatchEvent(new CustomEvent('removed', { detail: { stale } }));
        return;
      }
      this.status.lastSync = Date.now();
      await db.kvSet('lastSync', this.status.lastSync);
      await this.refreshPending();
      this.emitStatus('ok');
      if (changed.length) this.dispatchEvent(new CustomEvent('remote', { detail: changed }));
    } catch (err) {
      await this.refreshPending();
      if (err instanceof TypeError || err.name === 'AbortError') {
        this.emitStatus(navigator.onLine ? 'unreachable' : 'offline', err.message);
      } else {
        this.emitStatus('error', err.message, err.code || '');
      }
    }
  }

  // INFO: true when in sync, false on a write conflict (412), 'forwarded' after a key switch,
  //       'removed' when a forward holds no key for this device
  async round(endpoint, keys, changed) {
    const etag = await db.kvGet('etag');
    const now = Date.now();
    const res = await request(endpoint, keys.token, { method: 'GET', headers: etag ? { 'If-None-Match': etag } : {} });

    let remoteEtag = null;
    let remote = [];
    if (res.status === 304) {
      remoteEtag = etag;
    } else if (res.ok) {
      remoteEtag = res.headers.get('ETag');
      const buf = new Uint8Array(await res.arrayBuffer());
      const blob = await decrypt(keys.aes, buf);
      if (blob.forward) return this.follow(blob.data);
      await this.noteSize(res, buf.length);
      remote = Array.isArray(blob.data?.records) ? blob.data.records : [];
      changed.push(...await db.applyRemote(remote, (r) => isCarried(r) || prunable(r, now)));
      changed.push(...await db.addCarried(remote.filter((r) => isCarried(r) && db.validRecord(r, now)), now - CARRY_MS));
    } else if (res.status !== 404) {
      throw await httpError(res);
    }

    // INFO: after the merge, so a name set on another device is kept
    await this.touchDevice(now);
    const sent = await db.getAll('outbox');

    // INFO: new posts mark 'carryAt' (no outbox entry each) – acknowledged like the outbox, only if unchanged
    const carryAt = await db.kvGet('carryAt', 0);
    const carrySent = carryAt <= await db.kvGet('carrySent', 0);
    let dirty;
    let records = null;
    let carry = null;
    if (res.status === 304) {
      dirty = sent.length > 0 || !carrySent;
    } else {
      const inVault = new Map(remote.filter((r) => db.validRecord(r, now)).map((r) => [`${r.kind}\u0000${r.id}`, r.updatedAt]));
      records = await db.prune((r) => prunable(r, now));
      carry = carried(await db.getAll('entries'), records, now);
      dirty = [...records, ...carry].some((r) => !(inVault.get(`${r.kind}\u0000${r.id}`) >= r.updatedAt));
    }

    if (!dirty) {
      if (records) await this.pinKeys(records);
      await db.kvSet('etag', remoteEtag);
      await db.outboxAck(sent);
      await db.kvSet('carrySent', carryAt);
      return true;
    }

    records ??= await db.prune((r) => prunable(r, now));
    carry ??= carried(await db.getAll('entries'), records, now);
    await this.pinKeys(records);
    const conditional = remoteEtag ? { 'If-Match': remoteEtag } : { 'If-None-Match': '*' };
    let put = await putSnapshot(endpoint, keys, [...records, ...carry], now, conditional);
    // INFO: vault over the server limit – drop the oldest finished items and the unsorted posts, try once more
    if (put.status === 413) {
      records = await shrink(records, put.size);
      put = await putSnapshot(endpoint, keys, records, now, conditional);
    }
    // INFO: 410 = the location became a forward meanwhile – the next round follows it
    if (put.status === 412 || put.status === 410) {
      await db.kvDel('etag');
      return false;
    }
    if (!put.ok) throw await httpError(put);
    await this.noteSize(put, put.size);
    await db.kvSet('etag', put.headers.get('ETag') || (await put.json()).etag);
    await db.outboxAck(sent);
    await db.kvSet('carrySent', carryAt);
    return true;
  }

  // INFO: local only, never part of the sync data – the last size this device read or wrote
  async noteSize(res, bytes) {
    const max = Number(res.headers.get('X-Sync-Max-Bytes'));
    this.status.size = { bytes, max: Number.isSafeInteger(max) && max > 0 ? max : DEFAULT_MAX_BYTES };
    await db.kvSet('syncSize', this.status.size);
  }

  async deriveKeys(key) {
    if (this.keys?.forKey !== key) this.keys = await deriveVaultKeys(key);
    return this.keys;
  }

  async follow(forward) {
    const id = await db.kvGet('deviceId');
    const own = (Array.isArray(forward?.envelopes) ? forward.envelopes : []).find((e) => e?.id === id);
    const pair = await db.kvGet('deviceKey');
    const key = own && pair ? await unwrapKey(own, pair.priv) : null;
    if (!key) return 'removed';
    await db.kvSet('vaultKey', key);
    await db.kvDel('etag');
    await db.outboxAll();
    return 'forwarded';
  }

  // INFO: new vault key → full snapshot to the new location → forward at the old location (If-Match, so no
  //       change of another device is lost) → switch locally. A failed attempt leaves an orphan that expires.
  //       exclude: device ids that never get the new key, whatever the merged device list says
  async rotateKey({ exclude = [] } = {}) {
    if (!navigator.onLine) throw Object.assign(new Error('offline'), { code: 'offline' });
    clearTimeout(this.debounce);
    this.debounce = null;
    while (this.running) await this.running.catch(() => {});
    this.running = this.rotateOnce(exclude).finally(() => {
      this.running = null;
      if (this.again) {
        this.again = false;
        this.run();
      }
    });
    try {
      await this.running;
      this.emitStatus('ok');
    } catch (err) {
      this.emitStatus('error', err.message, err.code || '');
      throw err;
    }
  }

  async rotateOnce(exclude = []) {
    this.emitStatus('syncing');
    const endpoint = await syncEndpoint();
    for (let attempt = 0; attempt < 3; attempt++) {
      const oldKey = await db.kvGet('vaultKey');
      if (!oldKey) throw new Error('Not paired.');
      const old = await this.deriveKeys(oldKey);
      let done = false;
      for (let round = 0; round < MAX_ROUNDS && !done; round++) {
        done = await this.round(endpoint, old, []);
        if (done === 'forwarded' || done === 'removed') throw Object.assign(new Error('The vault changed meanwhile – try again.'), { code: 'conflict' });
      }
      if (!done) continue;

      // INFO: marked only after the merge and only in the new vault: a removed device cannot undo its removal, and
      //       the old vault never shows it, so it cannot write its own forward before ours is final
      for (const id of exclude) await this.markRemoved(id);
      const now = Date.now();
      const newKey = randomKey();
      const next = await deriveVaultKeys(newKey);
      const holders = await this.keyHolders(exclude);
      const envelopes = await Promise.all(holders.map((d) => wrapKey(newKey, d.id, d.data.pub)));

      let records = await db.prune((r) => prunable(r, now));
      let created = await putSnapshot(endpoint, next, records, now, { 'If-None-Match': '*' });
      if (created.status === 413) {
        records = await shrink(records, created.size);
        created = await putSnapshot(endpoint, next, records, now, { 'If-None-Match': '*' });
      }
      if (!created.ok) throw await httpError(created);
      await this.noteSize(created, created.size);
      const newEtag = created.headers.get('ETag') || (await created.json()).etag;

      const moved = await request(endpoint, old.token, {
        method: 'PUT',
        body: await encrypt(old.aes, { v: 1, at: now, envelopes }, MAGIC_FORWARD, AAD_FORWARD),
        headers: { 'Content-Type': 'application/octet-stream', 'If-Match': await db.kvGet('etag') },
      });
      if (moved.status === 412 || moved.status === 410) continue;
      if (!moved.ok) throw await httpError(moved);

      await db.kvSet('vaultKey', newKey);
      await db.kvSet('etag', newEtag);
      this.keys = next;
      return;
    }
    throw Object.assign(new Error('Too many concurrent changes – try again.'), { code: 'conflict' });
  }

  async createVault() {
    await this.joinVault(randomKey());
  }

  async joinVault(key) {
    if (!isValidKey(key)) throw new Error('Invalid vault key.');
    await db.kvSet('vaultKey', key);
    await db.kvDel('etag');
    await db.kvDel('syncSize');
    this.status.size = null;
    await db.kvDel('deviceId');
    await db.kvDel('deviceKey');
    await db.kvDel('pubPins');
    await db.kvDel('revoked');
    await db.outboxAll();
    // INFO: the vault key lives in IndexedDB – ask the browser not to evict it under storage pressure
    navigator.storage?.persist?.().catch(() => {});
    return this.run();
  }

  // INFO: announce = remove this device from the list of the other devices first (best effort)
  async leaveVault({ announce = true } = {}) {
    const id = await db.kvGet('deviceId');
    if (announce && id && navigator.onLine && await db.kvGet('vaultKey')) {
      this.leaving = true;
      try {
        await this.removeDevice(id, { sync: false });
        await this.run();
      } finally {
        this.leaving = false;
      }
    }
    await db.kvDel('vaultKey');
    await db.kvDel('etag');
    await db.kvDel('syncSize');
    this.status.size = null;
    await db.kvDel('deviceId');
    await db.kvDel('deviceKey');
    await db.kvDel('pubPins');
    await db.kvDel('revoked');
    await db.outboxClear();
    this.keys = null;
    await this.refreshPending();
    this.emitStatus('local');
  }

  // INFO: device list – records {kind:'device', id, data:{name, platform, since, seen, pub, r?}} inside the encrypted vault.
  //       removeDevice() marks the record; revoke() also rotates the key so the removed device is locked out.
  //       pubChanged: the public key differs from the one first seen for this id – such a device gets no new key.
  async devices() {
    const all = (await db.getAll('records')).filter((r) => r.kind === 'device');
    const pins = await this.pinKeys(all);
    return all
      .filter((r) => !r.data.r)
      .map((r) => (pins[r.id] && r.data.pub !== pins[r.id] ? { ...r, pubChanged: true } : r))
      .sort((a, b) => (b.data.seen || 0) - (a.data.seen || 0));
  }

  async idleDevices(now = Date.now()) {
    const own = await db.kvGet('deviceId');
    return (await this.devices()).filter((d) => isIdleDevice(d, own, now));
  }

  // INFO: trust on first use – the first public key seen for a device id is kept
  async pinKeys(records) {
    const pins = await db.kvGet('pubPins', {});
    let added = false;
    for (const r of records) {
      if (r.kind === 'device' && typeof r.data.pub === 'string' && !Object.hasOwn(pins, r.id)) {
        pins[r.id] = r.data.pub;
        added = true;
      }
    }
    if (added) await db.kvSet('pubPins', pins);
    return pins;
  }

  // INFO: devices that get a wrapped new key: pinned key unchanged, not removed/revoked, no key of a revoked device
  async keyHolders(exclude = []) {
    const out = new Set([...exclude, ...await db.kvGet('revoked', [])]);
    const all = (await db.getAll('records')).filter((r) => r.kind === 'device');
    const pins = await this.pinKeys(all);
    const outPubs = new Set(all.filter((r) => out.has(r.id)).map((r) => r.data.pub).concat([...out].map((id) => pins[id])).filter(Boolean));
    return (await this.devices()).filter((d) => typeof d.data.pub === 'string' && !d.pubChanged && !out.has(d.id) && !outPubs.has(d.data.pub));
  }

  async renameDevice(id, name) {
    const cur = await db.get('records', ['device', id]);
    const clean = String(name ?? '').trim().slice(0, DEVICE_NAME_MAX);
    if (!cur || !clean) return;
    await db.putLocal([{ ...cur, data: { ...cur.data, name: clean }, updatedAt: nextStamp(cur) }]);
    this.schedule(0);
  }

  async removeDevice(id, { sync = true } = {}) {
    if (!await this.markRemoved(id)) return;
    if (sync) this.schedule(0);
  }

  async markRemoved(id) {
    const cur = await db.get('records', ['device', id]);
    if (!cur) return false;
    await db.putLocal([{ ...cur, data: { ...cur.data, r: 1 }, updatedAt: nextStamp(cur) }]);
    return true;
  }

  // WARNING: the removed device keeps whatever it already downloaded – only future changes are protected
  async revoke(id) {
    if (!navigator.onLine) throw Object.assign(new Error('offline'), { code: 'offline' });
    const revoked = await db.kvGet('revoked', []);
    if (!revoked.includes(id)) await db.kvSet('revoked', [...revoked, id]);
    await this.rotateKey({ exclude: [id] });
  }

  async ownDeviceRemoved() {
    const id = await db.kvGet('deviceId');
    return !!id && !!(await db.get('records', ['device', id]))?.data?.r;
  }

  // INFO: creates this device's record (with its public key) on the first sync, refreshes "seen" at most hourly
  async touchDevice(now) {
    let id = await db.kvGet('deviceId');
    if (!id) {
      id = b64uEncode(crypto.getRandomValues(new Uint8Array(16)));
      await db.kvSet('deviceId', id);
    }
    let pair = await db.kvGet('deviceKey');
    if (!pair) {
      // INFO: the private key is non-extractable – it can be used on this device, never exported
      const kp = await crypto.subtle.generateKey(ECDH, false, ['deriveBits']);
      pair = { priv: kp.privateKey, pub: b64uEncode(new Uint8Array(await crypto.subtle.exportKey('raw', kp.publicKey))) };
      await db.kvSet('deviceKey', pair);
    }
    const cur = await db.get('records', ['device', id]);
    if (cur?.data?.r || (cur && cur.data.pub === pair.pub && now - (cur.data.seen || 0) < DEVICE_TOUCH_MS)) return;
    const platform = describeDevice();
    await db.putLocal([{
      kind: 'device', id, updatedAt: now,
      data: { name: cur?.data?.name || platform, platform, since: cur?.data?.since || now, seen: now, pub: pair.pub },
    }]);
  }

  async wipeServer() {
    const key = await db.kvGet('vaultKey');
    if (!key) return;
    const res = await request(await syncEndpoint(), (await this.deriveKeys(key)).token, { method: 'DELETE' });
    if (!res.ok && res.status !== 404) throw await httpError(res);
    await db.kvDel('etag');
  }
}

// INFO: newer than the current version, even if that one carries a (skewed) future timestamp within the limit
function nextStamp(cur, now = Date.now()) {
  return cur.updatedAt <= now + db.MAX_SKEW_MS ? Math.max(now, cur.updatedAt + 1) : now;
}

// INFO: only a hint – nothing is removed without the user; a device without any timestamp is never flagged
export function isIdleDevice(d, own, now) {
  const at = d.data?.seen || d.data?.since;
  return d.id !== own && !!at && now - at >= DEVICE_IDLE_MS;
}

// INFO: deterministic on every device, so pruned records cannot be resurrected by an old device
export function prunable(r, now) {
  const age = now - r.updatedAt;
  if (r.kind === 'item') {
    const s = r.data?.s;
    return (s === 'dismissed' || s === 'new') ? age >= PRUNE_TRIAGED_MS : s === 'done' && age >= PRUNE_AFTER_MS;
  }
  if (age < PRUNE_AFTER_MS) return false;
  if (r.kind === 'feed') return !!r.data?.d;
  return r.kind === 'device';
}

// INFO: what the vault carries – dismissed items only what the feed stats and the search need, "new" only the state
//       (unsorted posts from carried() keep what the Inbox shows)
export function slim(r) {
  if (r.kind !== 'item' || isCarried(r)) return r;
  const { s, f, t, u } = r.data;
  if (s === 'new') return { ...r, data: { s } };
  if (s !== 'dismissed') return r;
  const data = { s };
  if (f) data.f = f;
  if (t) data.t = t;
  if (u) data.u = u;
  return { ...r, data };
}

// INFO: an unsorted post in the sync data ("new" + c:1) – built from the local entries at upload, never a local
//       record, so it cannot override a decision. updatedAt = published time, which a decision made after seeing the
//       post always beats – also on older devices that merge it as a plain record (last write wins).
export const isCarried = (r) => r?.kind === 'item' && r.data?.s === 'new' && r.data.c === 1;

// INFO: entries of followed feeds without a decision, with a believable date inside CARRY_MS – newest CARRY_MAX
export function carried(entries, records, now) {
  const decided = new Set(), live = new Set();
  for (const r of records) {
    if (r.kind === 'item') decided.add(r.id);
    else if (r.kind === 'feed' && !r.data.d) live.add(r.id);
  }
  const out = [];
  for (const e of entries) {
    const ts = Date.parse(e.publishedAt || '');
    if (!live.has(e.feedId) || decided.has(e.id) || !e.url || !(ts <= now && ts <= (e.firstSeen || now)) || now - ts >= CARRY_MS) continue;
    const data = { s: 'new', c: 1, f: e.feedId, u: e.url, p: e.publishedAt };
    if (e.title && e.title !== e.url) data.t = e.title;
    if (e.image) data.i = e.image;
    out.push({ kind: 'item', id: e.id, updatedAt: ts, data });
  }
  return out.sort((a, b) => b.updatedAt - a.updatedAt).slice(0, CARRY_MAX);
}

// INFO: how full the sync data is; null until this device read or wrote it once
export function syncFill(size) {
  if (!(size?.bytes >= 0)) return null;
  const max = size.max > 0 ? size.max : DEFAULT_MAX_BYTES;
  const ratio = size.bytes / max;
  return { bytes: size.bytes, max, percent: Math.min(100, Math.floor(ratio * 100)), nearlyFull: ratio >= NEARLY_FULL };
}

export const snapshot = (records, now) => ({ v: 1, at: now, records: records.map(slim) });

async function putSnapshot(endpoint, keys, records, now, conditional) {
  const body = await encrypt(keys.aes, snapshot(records, now), MAGIC, AAD);
  const res = await request(endpoint, keys.token, { method: 'PUT', body, headers: { 'Content-Type': 'application/octet-stream', ...conditional } });
  return Object.assign(res, { size: body.length });
}

// INFO: after a 413 – deletes the oldest finished items (done / dismissed / new) locally, as many as the
//       size estimate says; the other devices do the same when their upload hits the limit
async function shrink(records, size) {
  const finished = records.filter((r) => r.kind === 'item' && ['done', 'dismissed', 'new'].includes(r.data.s))
    .sort((a, b) => a.updatedAt - b.updatedAt);
  const excess = Math.ceil(records.length * (1 - TOO_LARGE_TARGET / Math.max(size, TOO_LARGE_TARGET + 1)));
  const drop = new Set(finished.slice(0, excess).map((r) => `${r.kind}\u0000${r.id}`));
  return db.prune((r) => drop.has(`${r.kind}\u0000${r.id}`));
}

function describeDevice() {
  const ua = navigator.userAgent;
  const os = /Android/.test(ua) ? 'Android'
    : /iPhone/.test(ua) ? 'iPhone'
    : /iPad/.test(ua) || (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) ? 'iPad'
    : /Windows/.test(ua) ? 'Windows'
    : /Macintosh|Mac OS X/.test(ua) ? 'macOS'
    : /CrOS/.test(ua) ? 'ChromeOS'
    : /Linux/.test(ua) ? 'Linux' : '';
  const browser = /Edg\//.test(ua) ? 'Edge'
    : /SamsungBrowser/.test(ua) ? 'Samsung Internet'
    : /Firefox|FxiOS/.test(ua) ? 'Firefox'
    : /OPR\//.test(ua) ? 'Opera'
    : /Chrome|CriOS/.test(ua) ? 'Chrome'
    : /Safari/.test(ua) ? 'Safari' : '';
  return [os, browser].filter(Boolean).join(' · ') || 'Browser';
}

export function cryptoAvailable() {
  return !!(window.isSecureContext && crypto?.subtle);
}

export async function deriveVaultKeys(key) {
  const base = await crypto.subtle.importKey('raw', b64uDecode(key), 'HKDF', false, ['deriveBits', 'deriveKey']);
  const hkdf = (info) => ({ name: 'HKDF', hash: 'SHA-256', salt: new Uint8Array(0), info: new TextEncoder().encode(`newsreader-sync-v1 ${info}`) });
  const token = b64uEncode(new Uint8Array(await crypto.subtle.deriveBits(hkdf('auth'), base, 256)));
  const aes = await crypto.subtle.deriveKey(hkdf('enc'), base, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt']);
  return { forKey: key, token, aes };
}

// INFO: ephemeral-static ECDH per device; the device id is bound into HKDF info and AAD
async function wrapSecret(shared, id) {
  const base = await crypto.subtle.importKey('raw', shared, 'HKDF', false, ['deriveKey']);
  return crypto.subtle.deriveKey(
    { name: 'HKDF', hash: 'SHA-256', salt: new Uint8Array(0), info: new TextEncoder().encode(`newsreader-sync-v1 wrap ${id}`) },
    base, { name: 'AES-GCM', length: 256 }, false, ['encrypt', 'decrypt'],
  );
}

export async function wrapKey(vaultKey, id, pub) {
  const peer = await crypto.subtle.importKey('raw', b64uDecode(pub), ECDH, false, []);
  const eph = await crypto.subtle.generateKey(ECDH, true, ['deriveBits']);
  const aes = await wrapSecret(await crypto.subtle.deriveBits({ name: 'ECDH', public: peer }, eph.privateKey, 256), id);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: new TextEncoder().encode(id) }, aes, b64uDecode(vaultKey));
  return {
    id,
    epk: b64uEncode(new Uint8Array(await crypto.subtle.exportKey('raw', eph.publicKey))),
    iv: b64uEncode(iv),
    ct: b64uEncode(new Uint8Array(ct)),
  };
}

export async function unwrapKey(env, priv) {
  try {
    const epk = await crypto.subtle.importKey('raw', b64uDecode(env.epk), ECDH, false, []);
    const aes = await wrapSecret(await crypto.subtle.deriveBits({ name: 'ECDH', public: epk }, priv, 256), env.id);
    const raw = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: b64uDecode(env.iv), additionalData: new TextEncoder().encode(env.id) }, aes, b64uDecode(env.ct));
    const key = b64uEncode(new Uint8Array(raw));
    return isValidKey(key) ? key : null;
  } catch {
    return null;
  }
}

export async function encrypt(aes, obj, magic, aad) {
  let plain = new TextEncoder().encode(JSON.stringify(obj));
  let flags = 0;
  if ('CompressionStream' in window) {
    plain = new Uint8Array(await new Response(new Blob([plain]).stream().pipeThrough(new CompressionStream('gzip'))).arrayBuffer());
    flags |= FLAG_GZIP;
  }
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: aad }, aes, plain));
  const out = new Uint8Array(4 + 1 + 12 + ct.length);
  out.set(magic, 0);
  out[4] = flags;
  out.set(iv, 5);
  out.set(ct, 17);
  return out;
}

// INFO: { forward: bool, data } – exported like encrypt() for the JS ↔ Dart test vectors (tests/js/sync-vectors.test.mjs)
export async function decrypt(aes, buf) {
  const is = (magic) => magic.every((b, i) => buf[i] === b);
  const forward = is(MAGIC_FORWARD);
  if (buf.length < 33 || (!forward && !is(MAGIC))) throw Object.assign(new Error('Unknown vault format on the server.'), { code: 'format' });
  const flags = buf[4];
  let plain;
  try {
    plain = new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-GCM', iv: buf.slice(5, 17), additionalData: forward ? AAD_FORWARD : AAD }, aes, buf.slice(17)));
  } catch {
    throw Object.assign(new Error('Vault could not be decrypted – wrong key or damaged data.'), { code: 'decrypt' });
  }
  if (flags & FLAG_GZIP) plain = await gunzip(plain);
  return { forward, data: JSON.parse(new TextDecoder().decode(plain)) };
}

// INFO: streamed with a byte counter – a small gzip bomb must not exhaust memory
export async function gunzip(bytes, max = MAX_PLAIN_BYTES) {
  const reader = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('gzip')).getReader();
  const chunks = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > max) {
      reader.cancel().catch(() => {});
      throw Object.assign(new Error('Vault too large after decompression.'), { code: 'format' });
    }
    chunks.push(value);
  }
  const out = new Uint8Array(size);
  let at = 0;
  for (const c of chunks) { out.set(c, at); at += c.length; }
  return out;
}

export async function serverBase() {
  const s = await db.kvGet('server');
  return s || defaultServer();
}

export function defaultServer() {
  // INFO: News is served from <server>/app/
  return new URL('../', location.href).href;
}

async function syncEndpoint() {
  return new URL('api/sync', await serverBase()).href;
}

async function request(url, token, init) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 20000);
  try {
    return await fetch(url, {
      ...init,
      signal: ctrl.signal,
      cache: 'no-store',
      headers: { ...(init.headers || {}), Authorization: `Bearer ${token}` },
    });
  } finally {
    clearTimeout(timer);
  }
}

async function httpError(res) {
  let body = null;
  try { body = await res.json(); } catch { /* INFO: not JSON */ }
  const msg = body?.error?.message || `Sync server answered HTTP ${res.status}`;
  return Object.assign(new Error(msg), { status: res.status, code: body?.error?.code });
}

function b64uEncode(bytes) {
  return btoa(String.fromCharCode(...bytes)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function b64uDecode(str) {
  const b64 = str.replace(/-/g, '+').replace(/_/g, '/');
  return Uint8Array.from(atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4)), (c) => c.charCodeAt(0));
}

function randomKey() {
  return b64uEncode(crypto.getRandomValues(new Uint8Array(32)));
}

export function isValidKey(key) {
  return typeof key === 'string' && /^[A-Za-z0-9_-]{43}$/.test(key);
}
