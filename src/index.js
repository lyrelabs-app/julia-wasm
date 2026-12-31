// src/index.js — Public ESM entrypoint for julia-wasm (TeXlyre-aligned API)
export { JuliaRunner } from './runner.js';
export { WasmGCJulia, WhiskJulia, LegacyJulia } from './engines.js';
export { MultiAbiPackageClient } from './pkg-client.js';
export { loadCatalog, selectProfile, detectBrowserFeatures } from './catalog.js';
