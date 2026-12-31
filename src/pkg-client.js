// web/pkg-client.js — Multi-ABI Variable Package Server client with fallback list & IndexedDB cache
const DB_NAME = 'julia-wasm-pkg-cache-v1';
const STORE_NAME = 'artifacts';

function openDb() {
    return new Promise((resolve, reject) => {
        if (typeof indexedDB === 'undefined') return resolve(null);
        const req = indexedDB.open(DB_NAME, 1);
        req.onupgradeneeded = () => req.result.createObjectStore(STORE_NAME);
        req.onsuccess = () => resolve(req.result);
        req.onerror = () => reject(req.error);
    });
}

async function cacheGet(key) {
    const db = await openDb();
    if (!db) return null;
    return new Promise((resolve, reject) => {
        const req = db.transaction(STORE_NAME, 'readonly').objectStore(STORE_NAME).get(key);
        req.onsuccess = () => resolve(req.result || null);
        req.onerror = () => reject(req.error);
    });
}

async function cachePut(key, val) {
    const db = await openDb();
    if (!db) return;
    return new Promise((resolve, reject) => {
        const tx = db.transaction(STORE_NAME, 'readwrite');
        tx.objectStore(STORE_NAME).put(val, key);
        tx.oncomplete = () => resolve();
        tx.onerror = () => reject(tx.error);
    });
}

async function sha256Hex(buffer) {
    const digest = await crypto.subtle.digest('SHA-256', buffer);
    return Array.from(new Uint8Array(digest)).map((b) => b.toString(16).padStart(2, '0')).join('');
}

export class MultiAbiPackageClient {
    constructor({ abiHash, servers = [], authToken = '' }) {
        this.abiHash = abiHash;
        this.servers = servers.map((u) => u.trim().replace(/\/+$/, '')).filter(Boolean);
        this.authToken = authToken.trim();
    }

    _headers(extra = {}) {
        const h = { 'X-Julia-ABI': this.abiHash, ...extra };
        if (this.authToken) h.Authorization = `Bearer ${this.authToken}`;
        return h;
    }

    async probeFirstCompatibleServer() {
        const errors = [];
        for (const base of this.servers) {
            try {
                const resp = await fetch(`${base}/v1/info`, { mode: 'cors', headers: this._headers() });
                if (!resp.ok) throw new Error(`HTTP ${resp.status}`);
                const info = await resp.json();
                const profiles = info.profiles || [];
                const abiMatches = info.abiHash === this.abiHash || profiles.some((p) => p.abiHash === this.abiHash);
                return { ...info, serverUrl: base, abiMatches };
            } catch (err) {
                errors.push(`${base}: ${err.message}`);
            }
        }
        throw new Error(errors.length ? errors.join(' | ') : 'No variable package server configured.');
    }

    async fetchPackage(name, { version = '' } = {}) {
        const cacheKey = `${this.abiHash}:${name}:${version || 'latest'}`;
        const cached = await cacheGet(cacheKey);
        if (cached) return { ...cached, source: 'indexeddb-cache' };

        if (this.servers.length === 0) {
            throw new Error(`No variable package server configured to fetch "${name}".`);
        }

        const errors = [];
        for (const base of this.servers) {
            try {
                const resp = await fetch(`${base}/v1/packages/compile`, {
                    method: 'POST',
                    mode: 'cors',
                    headers: this._headers({ 'Content-Type': 'application/json' }),
                    body: JSON.stringify({ name, version }),
                });
                const meta = await resp.json();
                if (!resp.ok) throw new Error(meta.error || `HTTP ${resp.status}`);

                const url = meta.artifactUrl.startsWith('http') ? meta.artifactUrl : `${base}${meta.artifactUrl}`;
                const binResp = await fetch(url, { mode: 'cors', headers: this._headers() });
                if (!binResp.ok) throw new Error(`Artifact HTTP ${binResp.status}`);
                const wasmBytes = new Uint8Array(await binResp.arrayBuffer());

                const actual = await sha256Hex(wasmBytes);
                if (meta.sha256 && actual !== meta.sha256) {
                    throw new Error(`SHA-256 mismatch for ${name}`);
                }
                const entry = { meta, wasmBytes };
                await cachePut(cacheKey, entry);
                return { ...entry, source: base };
            } catch (err) {
                errors.push(`${base}: ${err.message}`);
            }
        }
        throw new Error(`Failed to fetch ${name} from configured server(s): ${errors.join(' | ')}`);
    }
}
