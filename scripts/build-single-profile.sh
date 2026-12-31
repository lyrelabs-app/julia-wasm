#!/usr/bin/env bash
# scripts/build-single-profile.sh
# Compiles a single resolved Julia WASM profile into <out_dir>.
# Shared identically by local scripts/build.sh and parallel GitHub Actions matrix runners.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

BACKEND="${1:?backend required (wasmgc|wasmtarget|whisk|legacy-keno)}"
JULIA_VERSION="${2:?juliaVersion required}"
TRIM_LEVEL="${3:?trim required}"
OPT_LEVEL="${4:?opt required}"
ABI_HASH="${5:?abiHash required}"
OUT_DIR="${6:?out_dir required}"

WHISK_BUILD_SUBSTRATE="${WHISK_BUILD_SUBSTRATE:-0}"
BUNDLED_PACKAGES="${BUNDLED_PACKAGES:-}"
LEGACY_MIRROR_URL="${LEGACY_MIRROR_URL:-https://keno.github.io/julia-wasm-build}"

run_julia_version() {
  local ver="$1"
  shift
  if command -v juliaup >/dev/null 2>&1; then
    julia "+${ver}" "$@"
  else
    local actual
    actual="$(julia --startup-file=no -e 'print(VERSION)')"
    if [[ "$actual" != "$ver" ]]; then
      echo "Expected Julia $ver, found $actual. Select the matching Julia binary or use juliaup." >&2
      exit 1
    fi
    julia "$@"
  fi
}

mkdir -p "$OUT_DIR"
echo "==> Building profile ($BACKEND | Julia $JULIA_VERSION | trim=$TRIM_LEVEL | opt=$OPT_LEVEL | ABI=$ABI_HASH) -> $OUT_DIR"

case "$BACKEND" in
  wasmgc|wasmtarget)
    comp="WasmCodegen"
    [[ "$BACKEND" == "wasmtarget" ]] && comp="WasmTarget"
    WASM_COMPILER="$comp" TRIM_LEVEL="$TRIM_LEVEL" OPT_LEVEL="$OPT_LEVEL" ABI_HASH="$ABI_HASH" \
      run_julia_version "$JULIA_VERSION" --project="$ROOT_DIR" "$ROOT_DIR/recipes/wasmgc/build_wasmgc.jl" "$OUT_DIR"
    ;;
  whisk)
    TRIM_LEVEL="$TRIM_LEVEL" OPT_LEVEL="$OPT_LEVEL" ABI_HASH="$ABI_HASH" \
    WHISK_BUILD_SUBSTRATE="$WHISK_BUILD_SUBSTRATE" BUNDLED_PACKAGES="$BUNDLED_PACKAGES" \
      run_julia_version "$JULIA_VERSION" --project="$ROOT_DIR" "$ROOT_DIR/recipes/whisk/build_whisk.jl" "$OUT_DIR"
    ;;
  legacy-keno)
    JULIA_VERSION="$JULIA_VERSION" ABI_HASH="$ABI_HASH" LEGACY_MIRROR_URL="$LEGACY_MIRROR_URL" \
      bash "$ROOT_DIR/recipes/legacy-keno/fetch_or_build.sh" "$OUT_DIR"
    ;;
  *)
    echo "ERROR: Unknown backend $BACKEND" >&2
    exit 1
    ;;
esac

if find "$OUT_DIR" -name "*.wasm" | grep -q .; then
  python3 "$ROOT_DIR/scripts/inspect-wasm.py" "$OUT_DIR" --out-json "$OUT_DIR/wasm-inspect.json"
fi
