#!/usr/bin/env bash
# scripts/build.sh
# Builds multi-backend julia-wasm (dist-pages/) and exports the SHA-256 verified standalone bundle (dist-wasm/).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK_DIR="${WORK_DIR:-$ROOT_DIR/build-work}"
OUT_PAGES="${OUT_PAGES:-$ROOT_DIR/dist-pages}"
OUT_WASM="${OUT_WASM:-$ROOT_DIR/dist-wasm}"

BUILD_PROFILES="${BUILD_PROFILES:-wasmgc:1.13.6:safe:Oz,whisk:1.13.4:full-compiler:O2,legacy-keno:1.3.0-wasm:no:O2}"
BUNDLED_PACKAGES="${BUNDLED_PACKAGES:-}"
DEFAULT_PKG_SERVER="${DEFAULT_PKG_SERVER:-}"
WHISK_BUILD_SUBSTRATE="${WHISK_BUILD_SUBSTRATE:-0}"
LEGACY_MIRROR_URL="${LEGACY_MIRROR_URL:-https://keno.github.io/julia-wasm-build}"

MATRIX_JSON="$WORK_DIR/resolved-packages.json"
STAGE_DIR="$WORK_DIR/staged-profiles"

mkdir -p "$WORK_DIR" "$STAGE_DIR" "$OUT_PAGES" "$OUT_WASM"

SUBSTRATE_FLAG=""
if [[ "$WHISK_BUILD_SUBSTRATE" == "1" ]]; then
  SUBSTRATE_FLAG="--whisk-build-substrate"
fi

echo "==> Resolving julia-wasm build profiles ..."
python3 "$ROOT_DIR/scripts/resolve-packages.py" \
  --profiles "$BUILD_PROFILES" \
  --bundled-packages "$BUNDLED_PACKAGES" \
  --default-pkg-server "$DEFAULT_PKG_SERVER" \
  $SUBSTRATE_FLAG \
  --out-json "$MATRIX_JSON"

if command -v julia >/dev/null 2>&1; then
  echo "==> Running native Julia differential oracle on content/ examples ..."
  julia --project="$ROOT_DIR" "$ROOT_DIR/tests/test_julia_examples.jl"
fi

rm -rf "$STAGE_DIR" && mkdir -p "$STAGE_DIR"

while IFS=$'\t' read -r pid backend jver trim opt abi; do
  WHISK_BUILD_SUBSTRATE="$WHISK_BUILD_SUBSTRATE" \
  BUNDLED_PACKAGES="$BUNDLED_PACKAGES" \
  LEGACY_MIRROR_URL="$LEGACY_MIRROR_URL" \
    bash "$ROOT_DIR/scripts/build-single-profile.sh" "$backend" "$jver" "$trim" "$opt" "$abi" "$STAGE_DIR/$pid"
done < <(python3 - "$MATRIX_JSON" <<'PY'
import json, sys
for p in json.load(open(sys.argv[1]))["profiles"]:
    print("\t".join([p["id"], p["backend"], p["juliaVersion"], p["trim"], p["optimize"], p["abiHash"]]))
PY
)

echo "==> Packing standalone verified WASM bundle -> $OUT_WASM"
python3 "$ROOT_DIR/scripts/pack-assets.py" \
  --stage-dir "$STAGE_DIR" \
  --matrix-json "$MATRIX_JSON" \
  --out-dir "$OUT_WASM"

echo "==> Staging static landing page & metadata -> $OUT_PAGES"
bash "$ROOT_DIR/scripts/stage-pages.sh" "$OUT_WASM" "$OUT_PAGES"
