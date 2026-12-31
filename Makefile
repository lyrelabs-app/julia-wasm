SHELL := /bin/bash
# Comma-separated backend:julia_version:trim[:opt] matrix specs
# Backends : wasmgc | wasmtarget | whisk | legacy-keno
# Versions : 1.13.6 (latest stable), 1.14.0-rc2, 1.13.4, 1.12.7, 1.3.0-wasm
# Trims    : safe | unsafe-warn | unsafe | no | full-compiler
# Opts     : Oz | Os | O3 | O2 | O0
BUILD_PROFILES ?= wasmgc:1.13.6:safe:Oz,whisk:1.13.4:full-compiler:O2,legacy-keno:1.3.0-wasm:no:O2
BUNDLED_PACKAGES ?=
DEFAULT_PKG_SERVER ?=
WHISK_BUILD_SUBSTRATE ?= 0
LEGACY_MIRROR_URL ?= https://keno.github.io/julia-wasm-build
PORT ?= 8185
PKG_SERVER_PORT ?= 8787

.PHONY: help build build-compact build-whisk build-whisk-latest build-legacy build-docker build-server-docker download-assets serve pages-example serve-pkg-server serve-pkg-mock test test-julia test-node test-browser clean

help:
	@echo "Targets:"
	@echo "  make build               Compile multi-backend Julia WASM profiles + Pages site"
	@echo "  make build-compact       Compile compact WasmGC profile on latest Julia 1.13.6 (trim=safe, -Oz)"
	@echo "  make build-whisk         Compile Whisk full C runtime on Julia 1.13.4 (trim=safe + full-compiler)"
	@echo "  make build-whisk-latest  Compile Whisk C runtime on latest Julia 1.13.6 (rebuilds Whisk substrate)"
	@echo "  make build-legacy        Stage legacy 2019-2020 Keno/julia-wasm Emscripten wasm32 runtime"
	@echo "  make build-docker        Build inside reproducible multi-Julia Docker container"
	@echo "  make build-server-docker Build standalone Docker image for the optional variable package server"
	@echo "  make download-assets     Download latest prebuilt julia-wasm release assets"
	@echo "  make serve               Serve dist-pages/ at http://127.0.0.1:$(PORT)"
	@echo "  make pages-example       Run TeXlyre-style example/github-pages-example server"
	@echo "  make serve-pkg-server    Start live Julia multi-ABI variable package server on :$(PKG_SERVER_PORT)"
	@echo "  make serve-pkg-mock      Start lightweight Python mock variable package server on :$(PKG_SERVER_PORT)"
	@echo "  make test                Run Python unit, workflow & multi-ABI server protocol tests"
	@echo "  make test-julia          Run native Julia differential oracle against content/ examples"
	@echo "  make test-node           Run Stage 1 Node.js SHA-256, catalog & WasmGC smoke tests"
	@echo "  make test-browser        Run Stage 2 Playwright Chromium verification against dist-pages/"
	@echo "  make clean               Remove build outputs"

build:
	BUILD_PROFILES="$(BUILD_PROFILES)" BUNDLED_PACKAGES="$(BUNDLED_PACKAGES)" DEFAULT_PKG_SERVER="$(DEFAULT_PKG_SERVER)" WHISK_BUILD_SUBSTRATE="$(WHISK_BUILD_SUBSTRATE)" LEGACY_MIRROR_URL="$(LEGACY_MIRROR_URL)" bash scripts/build.sh

build-compact:
	BUILD_PROFILES="wasmgc:1.13.6:safe:Oz" BUNDLED_PACKAGES="$(BUNDLED_PACKAGES)" DEFAULT_PKG_SERVER="$(DEFAULT_PKG_SERVER)" bash scripts/build.sh

build-whisk:
	BUILD_PROFILES="whisk:1.13.4:full-compiler:O2" BUNDLED_PACKAGES="$(BUNDLED_PACKAGES)" DEFAULT_PKG_SERVER="$(DEFAULT_PKG_SERVER)" bash scripts/build.sh

build-whisk-latest:
	BUILD_PROFILES="whisk:1.13.6:safe:O3,whisk:1.13.6:full-compiler:O2" WHISK_BUILD_SUBSTRATE=1 BUNDLED_PACKAGES="$(BUNDLED_PACKAGES)" DEFAULT_PKG_SERVER="$(DEFAULT_PKG_SERVER)" bash scripts/build.sh

build-legacy:
	BUILD_PROFILES="legacy-keno:1.3.0-wasm:no:O2" LEGACY_MIRROR_URL="$(LEGACY_MIRROR_URL)" bash scripts/build.sh

build-docker:
	mkdir -p dist-pages dist-wasm
	docker build -f build/Dockerfile -t julia-wasm-builder .
	docker run --rm \
		-e BUILD_PROFILES="$(BUILD_PROFILES)" \
		-e BUNDLED_PACKAGES="$(BUNDLED_PACKAGES)" \
		-e DEFAULT_PKG_SERVER="$(DEFAULT_PKG_SERVER)" \
		-e WHISK_BUILD_SUBSTRATE="$(WHISK_BUILD_SUBSTRATE)" \
		-v "$$(pwd)/dist-pages:/out/dist-pages" \
		-v "$$(pwd)/dist-wasm:/out/dist-wasm" \
		julia-wasm-builder

build-server-docker:
	docker build -f build/Dockerfile.server -t julia-wasm-pkg-server .

download-assets:
	node scripts/download-assets.mjs

serve:
	@test -f dist-pages/index.html || (echo "dist-pages/index.html not found. Run 'make build-docker' or 'make build' first." >&2; exit 1)
	python3 scripts/serve.py --dir dist-pages --port "$(PORT)"

pages-example: serve

serve-pkg-server:
	PKG_SERVER_PORT="$(PKG_SERVER_PORT)" JULIA_CATALOG_JSON="dist-wasm/package/catalog.json" julia --project=server server/pkg_server.jl

serve-pkg-mock:
	python3 server/pkg_server_mock.py --port "$(PKG_SERVER_PORT)" --catalog dist-wasm/package/catalog.json

test:
	python3 -m unittest discover -s tests -p "test_*.py" -v

test-julia:
	julia --project=. tests/test_julia_examples.jl

test-node:
	npm run test:node

test-browser:
	node tests/browser-smoke.mjs dist-pages test-artifacts

clean:
	rm -rf build-work dist-pages dist-wasm test-artifacts julia-wasm-assets.tar.gz SHA256SUMS
