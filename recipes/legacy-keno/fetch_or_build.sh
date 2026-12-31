#!/usr/bin/env bash
# recipes/legacy-keno/fetch_or_build.sh
# Stages the historical 2019-2020 Keno/julia-wasm wasm32 Emscripten interpreter build
# (https://keno.github.io/julia-wasm-build/) behind the unified julia-wasm adapter.
set -euo pipefail

OUT_DIR="${1:?OUT_DIR required}"
JULIA_VERSION="${JULIA_VERSION:-1.3.0-wasm}"
ABI_HASH="${ABI_HASH:-legacy}"
MIRROR_URL="${LEGACY_MIRROR_URL:-https://keno.github.io/julia-wasm-build}"

mkdir -p "$OUT_DIR"

cd "$OUT_DIR"
for file in hello-no-bysyncify.js hello-no-bysyncify.wasm hello.data; do
  if [[ "${LEGACY_OFFLINE:-0}" != "1" ]]; then
    curl --fail --location --retry 3 --max-time 120 "$MIRROR_URL/$file" -o "$file"
  fi
done
python3 - <<'VERIFY'
import hashlib
from pathlib import Path
for name, digest in {'hello-no-bysyncify.js': '01163846f53cd606b3ac177f1cd08f383fb0215f3a2e1313f57910d5df6bff64', 'hello-no-bysyncify.wasm': '027467183dff7f2e91574da93dbd1ea82f6875be1636d786212bb3c1b3538d45', 'hello.data': '8e9347b29cb8b4301cf40fdc4e1f4bdc51a7f06f3f12958fbd2730fba2ba38b1'}.items():
    if hashlib.sha256(Path(name).read_bytes()).hexdigest() != digest:
        raise SystemExit(f"Invalid Keno runtime asset: {name}")
VERIFY

cat > profile-meta.json <<EOF
{
  "backend": "legacy-keno",
  "compiler": "emscripten-kf-wasm",
  "juliaVersion": "${JULIA_VERSION}",
  "trim": "no",
  "optimize": "O2",
  "inBrowserCompiler": false,
  "abiHash": "${ABI_HASH}",
  "mirroredLocally": true,
  "remoteMirrorUrl": "${MIRROR_URL}",
  "entrypoint": "hello-no-bysyncify.wasm",
  "loaderJs": "hello-no-bysyncify.js",
  "notes": "Historical 2019-2020 Keno/julia-wasm Emscripten wasm32 interpreter (pre-1.6 kf/wasm branch).",
  "builtAtUtc": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
