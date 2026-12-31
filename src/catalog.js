// src/catalog.js
// Multi-backend, multi-version & trim-size profile selection for julia-wasm.

export async function loadCatalog(catalogUrl = './wasm/catalog.json') {
    const resp = await fetch(catalogUrl, { credentials: 'same-origin' });
    if (!resp.ok) throw new Error(`Failed to load julia-wasm catalog: HTTP ${resp.status}`);
    return resp.json();
}

export function detectBrowserFeatures() {
    const hasJSPI = typeof WebAssembly !== 'undefined' && typeof WebAssembly.Suspending === 'function';
    let hasMemory64 = false;
    try {
        hasMemory64 = WebAssembly.validate(
            new Uint8Array([0x00, 0x61, 0x73, 0x6d, 0x01, 0x00, 0x00, 0x00, 0x05, 0x03, 0x01, 0x04, 0x01]),
        );
    } catch {
        hasMemory64 = false;
    }
    return { hasJSPI, hasMemory64 };
}

export function selectProfile(catalog, options = {}) {
    const {
        engineMode = options.backend || 'auto', // 'wasmgc' | 'wasmtarget' | 'whisk' | 'legacy-keno' | 'auto'
        juliaVersion = null,
        trim = null,
        optimize = null,
        profileId = null,
        requireLiveRepl = false,
        maxBundleBytes = Infinity,
    } = options;

    const profiles = catalog?.profiles || [];
    if (profileId) {
        const exact = profiles.find((p) => p.id === profileId);
        if (!exact) throw new Error(`Unknown julia-wasm profileId: ${profileId}`);
        return exact;
    }

    const features = detectBrowserFeatures();
    const candidates = profiles.filter((p) => {
        if (engineMode !== 'auto' && p.backend !== engineMode) return false;
        if (juliaVersion && p.juliaVersion !== juliaVersion) return false;
        if (trim && p.trim !== trim) return false;
        if (optimize && p.optimize !== optimize) return false;
        if (requireLiveRepl && !p.supportsLiveRepl) return false;
        if (Number.isFinite(maxBundleBytes) && p.totalBytes > maxBundleBytes) return false;
        if (engineMode === 'auto' && p.backend === 'whisk' && !(features.hasMemory64 && features.hasJSPI)) {
            return false;
        }
        return true;
    });

    if (candidates.length === 0) {
        throw new Error(
            `No julia-wasm profile matches selection ${JSON.stringify({ engineMode, juliaVersion, trim, optimize, requireLiveRepl })}.`,
        );
    }
    return candidates[0];
}
