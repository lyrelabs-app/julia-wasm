// scripts/verify-node.mjs
// Stage 1 verification (mirroring xoctave-wasm/scripts/verify-node.mjs):
// Audits SHA-256 digests, julia-lock.json, catalog.json, and validates/executes compiled WasmGC binaries in Node.js.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { existsSync } from 'node:fs';
import { readFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

const distWasm = resolve(process.argv[2] || 'dist-wasm');
const manifestPath = join(distWasm, 'runtime-assets.json');
const catalogPath = join(distWasm, 'package', 'catalog.json');
const lockPath = join(distWasm, 'package', 'julia-lock.json');

assert.ok(existsSync(manifestPath), `Missing manifest: ${manifestPath}`);
assert.ok(existsSync(catalogPath), `Missing catalog: ${catalogPath}`);
assert.ok(existsSync(lockPath), `Missing lockfile: ${lockPath}`);

const manifest = JSON.parse(await readFile(manifestPath, 'utf8'));
const catalog = JSON.parse(await readFile(catalogPath, 'utf8'));
const lock = JSON.parse(await readFile(lockPath, 'utf8'));

assert.equal(manifest.profileCount, catalog.profiles.length);
assert.equal(lock.info.julia, manifest.juliaVersion);
assert.equal(lock.info.wasmBundleVersion, manifest.version);

for (const [rel, meta] of Object.entries(manifest.files)) {
    const full = join(distWasm, rel);
    assert.ok(existsSync(full), `Missing manifest file: ${rel}`);
    const data = await readFile(full);
    assert.equal(data.byteLength, meta.bytes, `Byte size mismatch for ${rel}`);
    const digest = createHash('sha256').update(data).digest('hex');
    assert.equal(digest, meta.hash, `SHA-256 mismatch for ${rel}`);
}

// Validate every compiled WasmGC .wasm binary with WebAssembly.validate & run if host is present
for (const p of catalog.profiles) {
    const pdir = join(distWasm, 'package', p.basePath);
    if (p.backend === 'wasmgc' || p.backend === 'wasmtarget') {
        const wasmPath = join(pdir, p.entrypoint || '01_linear_algebra.wasm');
        const host = await import(pathToFileURL(join(pdir, 'julia-host.mjs')).href);
        const { instance: { exports: api } } = await host.instantiate(await readFile(wasmPath));
        const vector = api.run_linear_algebra_smoke(40);
        assert.equal(api.result_length(vector), 9);
        assert.ok(Math.abs(api.result_at(vector, 0) - 4.9107142857) < 1e-6);
        assert.ok(api.result_at(vector, 3) < 1e-12);
    }
    console.log(
        `[PASS] Profile ${p.id} (${p.backend}, Julia ${p.juliaVersion}, trim=${p.trim}, -${p.optimize}, ${(p.totalBytes / 1024).toFixed(1)} KiB)`,
    );
}

console.log('NODE_JULIA_WASM_PASS');
