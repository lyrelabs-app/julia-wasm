#!/usr/bin/env bash
# scripts/stage-pages.sh
# Stages example/github-pages-example/, src/ SDK, content/ examples, and packed WASM bundle into dist-pages/.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_WASM="${1:?OUT_WASM required}"
OUT_PAGES="${2:?OUT_PAGES required}"

mkdir -p "$OUT_PAGES"
find "$OUT_PAGES" -mindepth 1 -maxdepth 1 -exec rm -rf {} +

cp "$ROOT_DIR/example/github-pages-example/index.html" "$OUT_PAGES/index.html"
cp "$ROOT_DIR/example/github-pages-example/styles.css" "$OUT_PAGES/styles.css"
cp "$ROOT_DIR/example/github-pages-example/app.js" "$OUT_PAGES/app.js"

mkdir -p "$OUT_PAGES/sdk" "$OUT_PAGES/wasm" "$OUT_PAGES/content"
cp -R "$ROOT_DIR/src/." "$OUT_PAGES/sdk/"
cp -R "$OUT_WASM/package/." "$OUT_PAGES/wasm/"
cp "$OUT_WASM/runtime-assets.json" "$OUT_PAGES/wasm/runtime-assets.json"
cp "$OUT_WASM/package/julia-lock.json" "$OUT_PAGES/wasm/julia-lock.json"
cp "$ROOT_DIR/content/"*.jl "$OUT_PAGES/content/"
touch "$OUT_PAGES/.nojekyll"

echo "==> Done."
echo "    Pages site      : $OUT_PAGES"
echo "    Standalone WASM : $OUT_WASM"
