// src/runner.js
// TeXlyre-style Runner API for Julia WebAssembly (aligned with BusyTexRunner & OctaveRunner).
import { loadCatalog, selectProfile } from './catalog.js';
import { MultiAbiPackageClient } from './pkg-client.js';

export class JuliaRunner {
    constructor(config = {}) {
        const basePath = (config.basePath || './wasm').replace(/\/+$/, '');
        this.config = {
            basePath,
            catalogUrl: config.catalogUrl || `${basePath}/catalog.json`,
            manifestUrl: config.manifestUrl || `${basePath}/runtime-assets.json`,
            workerUrl: config.workerUrl || './sdk/worker.js',
            engineMode: config.engineMode || config.backend || 'auto',
            juliaVersion: config.juliaVersion || null,
            trim: config.trim || null,
            optimize: config.optimize || null,
            profileId: config.profileId || null,
            requireLiveRepl: Boolean(config.requireLiveRepl),
            maxBundleBytes: config.maxBundleBytes ?? Infinity,
            remoteEndpoint: config.remoteEndpoint || config.packageServer || '',
            packageServers: Array.isArray(config.packageServers) ? config.packageServers : [],
            authToken: config.authToken || '',
            verbose: Boolean(config.verbose),
        };
        this._initialized = false;
        this._worker = null;
        this._seq = 0;
        this._pending = new Map();
        this.catalog = null;
        this.manifest = null;
        this.profile = null;
        this.pkgClient = null;
    }

    _rpc(type, payload) {
        if (!this._worker) throw new Error('JuliaRunner worker is not initialized.');
        return new Promise((resolve, reject) => {
            const id = ++this._seq;
            this._pending.set(id, { resolve, reject });
            this._worker.postMessage({ id, type, payload });
        });
    }

    async initialize(useWorker = true) {
        this._useWorker = Boolean(useWorker);
        const [cat, man] = await Promise.all([
            loadCatalog(this.config.catalogUrl),
            fetch(this.config.manifestUrl, { credentials: 'same-origin' })
                .then((r) => (r.ok ? r.json() : null))
                .catch(() => null),
        ]);
        this.catalog = cat;
        this.manifest = man;
        await this.selectProfile(this.config);
        this._initialized = true;
        return this.profile;
    }

    async selectProfile(overrides = {}) {
        if (!this.catalog) throw new Error('JuliaRunner must be initialized before selecting a profile.');
        const merged = { ...this.config, ...overrides };
        this.profile = selectProfile(this.catalog, merged);

        const servers = [
            ...merged.packageServers,
            ...(merged.remoteEndpoint ? [merged.remoteEndpoint] : []),
            ...(this.catalog.defaultPackageServer ? [this.catalog.defaultPackageServer] : []),
        ];
        this.pkgClient = new MultiAbiPackageClient({
            abiHash: this.profile.abiHash,
            servers,
            authToken: merged.authToken,
        });

        this.terminate();
        this._worker = new Worker(merged.workerUrl, { type: 'module' });
        this._worker.onerror = () => this.terminate();
        this._worker.onmessageerror = () => this.terminate();
        this._worker.onmessage = (event) => {
            const { id, ok, data, error } = event.data;
            const cb = this._pending.get(id);
            if (!cb) return;
            this._pending.delete(id);
            if (ok) cb.resolve(data);
            else cb.reject(new Error(error));
        };

        await this._rpc('init-profile', { profile: this.profile, baseUrl: new URL(merged.basePath, location.href).href });
        this._initialized = true;
        return this.profile;
    }

    setRemoteEndpoint(url, authToken = '') {
        this.config.remoteEndpoint = (url || '').trim().replace(/\/+$/, '');
        if (this.pkgClient) {
            this.pkgClient.servers = this.config.remoteEndpoint ? [this.config.remoteEndpoint] : [];
            if (authToken) this.pkgClient.authToken = authToken;
        }
    }

    async runExample(exampleId, args = []) {
        return this._rpc('run-example', { exampleId, args });
    }

    async eval(code) {
        return this._rpc('eval', { code });
    }

    async addPackage(name, opts = {}) {
        if (!this.profile?.supportsDynamicPkgServer) {
            throw new Error(
                `Backend "${this.profile?.backend}" does not support dynamic variable-server package loading.`,
            );
        }
        const { meta, wasmBytes, source } = await this.pkgClient.fetchPackage(name, opts);
        const loaded = await this._rpc('load-side-module', {
            name: meta.name,
            version: meta.version,
            sha256: meta.sha256,
            wasmBytes,
        });
        return { ...loaded, source };
    }

    getProfile() {
        return this.profile;
    }

    isInitialized() {
        return this._initialized;
    }

    terminate() {
        if (this._worker) {
            this._worker.terminate();
            this._worker = null;
        }
        for (const request of this._pending.values()) request.reject(new Error('Julia worker stopped'));
        this._pending.clear();
        this._initialized = false;
    }
}
