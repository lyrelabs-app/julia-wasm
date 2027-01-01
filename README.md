# julia-wasm

Run Julia in the browser with a Web Worker. The default build packages three profiles.

| Profile | Julia | Use |
| --- | --- | --- |
| WasmGC | 1.13.6 | Run the five numerical examples compiled from `content/`. |
| Whisk | 1.13.4 | Evaluate source and keep variables between commands. The browser needs WebAssembly memory64 and JSPI. |
| Keno | 1.3.0 development build | Run scripts in the older Emscripten interpreter. |

The compact examples have fixed entry points. To edit and run arbitrary Julia source, select **REPL**. Switching profiles starts a new worker and clears the session.

[Open the examples](https://lyrelabs-app.github.io/julia-wasm/) · [Browse releases](https://github.com/lyrelabs-app/julia-wasm/releases)

## Download a release

From this checkout, run the following command to download the latest archive and verify its SHA-256 checksum.

```sh
npm run download-assets -- ./public/core
```

The files are in `public/core/julia`. Set `JULIA_WASM_RELEASE_TAG` to select a specific release.

## Usage (Runner API)

```js
import { JuliaRunner, WhiskJulia } from 'julia-wasm';

const runner = new JuliaRunner({
  basePath: './wasm',
  engineMode: 'whisk',        // 'wasmgc' | 'wasmtarget' | 'whisk' | 'legacy-keno' | 'auto'
  juliaVersion: '1.13.4',     // '1.13.6' | '1.14.0-rc2' | '1.13.4' | '1.12.7' | '1.3.0-wasm'
  trim: 'full-compiler',      // 'safe' | 'unsafe-warn' | 'unsafe' | 'no' | 'full-compiler'
  optimize: 'O2',             // 'Oz' | 'Os' | 'O3' | 'O2' | 'O0'
  remoteEndpoint: 'http://127.0.0.1:8787',
});
await runner.initialize(true);

const whisk = new WhiskJulia(runner);
await whisk.addPackage('StaticArrays');
const res = await whisk.eval('using LinearAlgebra; eigvals([4 -1; -1 4])');
```

## Building from Source

```bash
# Build default three-profile matrix (Docker or local)
make build-docker   # or: make build
make test
make test-julia
make test-node

# Run the GitHub Pages example locally
npm run pages-example
# Open http://127.0.0.1:8185

# Optional variable package server (mock or live Julia)
make serve-pkg-mock     # or: make serve-pkg-server
```

## Browser Verification

```bash
npm install
npx playwright install --with-deps chromium
make test-browser
```

## License

The project uses the MIT licence. See `LICENSE` and `NOTICE` for copyright notices and dependency licences.
