#!/usr/bin/env python3
"""Resolve multi-backend, multi-version, trim-configurable julia-wasm build matrix & packages."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

DEFAULT_PROFILES = "wasmgc:1.13.6:safe:Oz,whisk:1.13.4:full-compiler:O2,legacy-keno:1.3.0-wasm:no:O2"

TRIM_LEVELS = {
    "safe": {
        "juliaFlag": "--trim=safe",
        "inBrowserCompiler": False,
        "approxSizeClass": "compact",
        "description": "Strictest trim: strips dynamic dispatch & compiler; smallest binary (KBs in WasmGC, ~5-12 MB in Whisk).",
    },
    "unsafe-warn": {
        "juliaFlag": "--trim=unsafe-warn",
        "inBrowserCompiler": False,
        "approxSizeClass": "compact-medium",
        "description": "Trims unreachable code while warning on unresolved dynamic calls.",
    },
    "unsafe": {
        "juliaFlag": "--trim=unsafe",
        "inBrowserCompiler": False,
        "approxSizeClass": "medium",
        "description": "Aggressive trim permitting unchecked dynamic calls without aborting compilation.",
    },
    "no": {
        "juliaFlag": "--trim=no",
        "inBrowserCompiler": False,
        "approxSizeClass": "large",
        "description": "Untrimmed runtime preserving full dynamic dispatch & reflection without in-browser LLVM.",
    },
    "full-compiler": {
        "juliaFlag": "--trim=no",
        "inBrowserCompiler": True,
        "approxSizeClass": "full-repl",
        "description": "Full Julia C runtime + in-browser LLVM compiler for live REPL evaluation and dynamic side-module loading (~190 MB / ~40 MB gzip).",
    },
}

OPT_LEVELS = {"O0", "O2", "O3", "Os", "Oz"}

BACKENDS = {
    "wasmgc": {
        "label": "Compact WasmGC (WasmCodegen.jl)",
        "compiler": "WasmCodegen.jl",
        "target": "wasm32-wasmgc",
        "supportedVersions": ["1.14.0-rc2", "1.13.6", "1.13.5", "1.13.4", "1.12.7"],
        "allowedTrims": ["safe", "unsafe-warn", "unsafe"],
        "supportsDynamicPkgServer": True,
        "supportsLiveRepl": False,
        "browserSupport": "Chrome 119+, Firefox 120+, Safari 18.2+, Node 22+",
    },
    "wasmtarget": {
        "label": "Compact WasmGC (WasmTarget.jl)",
        "compiler": "WasmTarget.jl",
        "target": "wasm32-wasmgc",
        "supportedVersions": ["1.14.0-rc2", "1.13.6", "1.13.5", "1.13.4", "1.12.7"],
        "allowedTrims": ["safe", "unsafe-warn", "unsafe"],
        "supportsDynamicPkgServer": True,
        "supportsLiveRepl": False,
        "browserSupport": "Chrome 119+, Firefox 120+, Safari 18.2+, Node 22+",
    },
    "whisk": {
        "label": "Full C Runtime (Whisk.jl wasm64 + JSPI)",
        "compiler": "Whisk.jl",
        "target": "wasm64-whisk-jspi",
        "prebuiltVersions": ["1.13.4", "1.12.7"],
        "supportedVersions": ["1.14.0-rc2", "1.13.6", "1.13.5", "1.13.4", "1.12.7"],
        "allowedTrims": ["safe", "unsafe-warn", "unsafe", "no", "full-compiler"],
        "supportsDynamicPkgServer": True,
        "supportsLiveRepl": True,
        "browserSupport": "Chrome/Edge 137+, Node 26+, Electron 38+ (wasm64 + JSPI)",
    },
    "legacy-keno": {
        "label": "Legacy 2019-2020 Runtime (Keno/julia-wasm Emscripten wasm32)",
        "compiler": "emscripten-kf-wasm",
        "target": "wasm32-unknown-emscripten",
        "supportedVersions": ["1.3.0-wasm", "1.4.0-wasm"],
        "allowedTrims": ["no", "full-compiler"],
        "supportsDynamicPkgServer": False,
        "supportsLiveRepl": True,
        "browserSupport": "Broad wasm32 browsers (historical interpreter-only Emscripten build)",
    },
}


def compute_abi_hash(backend: str, julia_version: str, trim: str) -> str:
    raw = f"backend={backend}|julia={julia_version}|trim={trim}"
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()[:16]


def parse_profile_spec(spec: str, whisk_build_substrate: bool = False) -> dict:
    parts = [p.strip() for p in spec.split(":") if p.strip()]
    if len(parts) < 3 or len(parts) > 4:
        raise ValueError(f"Invalid profile spec {spec!r}; expected backend:julia_version:trim[:opt]")
    backend, version, trim = parts[0], parts[1], parts[2]
    opt = parts[3] if len(parts) == 4 else ("Oz" if backend in {"wasmgc", "wasmtarget"} else "O2")

    if backend not in BACKENDS:
        raise ValueError(f"Unsupported backend {backend!r}; choose from {sorted(BACKENDS)}")
    bmeta = BACKENDS[backend]
    if version not in bmeta["supportedVersions"]:
        raise ValueError(f"Version {version!r} not in supportedVersions for {backend}: {bmeta['supportedVersions']}")
    if trim not in bmeta["allowedTrims"]:
        raise ValueError(f"Trim level {trim!r} not allowed for {backend}: {bmeta['allowedTrims']}")
    if opt not in OPT_LEVELS:
        raise ValueError(f"Unsupported optimization level {opt!r}; choose from {sorted(OPT_LEVELS)}")

    requires_substrate = backend == "whisk" and version not in bmeta.get("prebuiltVersions", [])
    if requires_substrate:
        substrate_mode = "source-substrate-enabled" if whisk_build_substrate else "source-substrate-required"
    else:
        substrate_mode = "prebuilt" if backend == "whisk" else "native"

    tmeta = TRIM_LEVELS[trim]
    profile_id = f"{backend}-{version}-{trim}-{opt}".replace(".", "_")
    return {
        "id": profile_id,
        "spec": f"{backend}:{version}:{trim}:{opt}",
        "backend": backend,
        "label": bmeta["label"],
        "compiler": bmeta["compiler"],
        "target": bmeta["target"],
        "juliaVersion": version,
        "trim": trim,
        "trimFlag": tmeta["juliaFlag"],
        "optimize": opt,
        "inBrowserCompiler": tmeta["inBrowserCompiler"],
        "approxSizeClass": tmeta["approxSizeClass"],
        "abiHash": compute_abi_hash(backend, version, trim),
        "substrateMode": substrate_mode,
        "supportsLiveRepl": bmeta["supportsLiveRepl"] and (trim in {"no", "full-compiler"}),
        "supportsDynamicPkgServer": bmeta["supportsDynamicPkgServer"],
        "browserSupport": bmeta["browserSupport"],
    }


def resolve_matrix(
    profile_specs: list[str],
    bundled_packages: list[str] | None = None,
    default_pkg_server: str = "",
    whisk_build_substrate: bool = False,
) -> dict:
    server_url = default_pkg_server.strip().rstrip("/")
    if server_url and not (server_url.startswith("http://") or server_url.startswith("https://")):
        raise ValueError(f"Invalid default package server URL: {server_url!r}")

    profiles = []
    seen = set()
    for raw in profile_specs:
        s = raw.strip()
        if not s:
            continue
        prof = parse_profile_spec(s, whisk_build_substrate=whisk_build_substrate)
        if prof["id"] not in seen:
            seen.add(prof["id"])
            profiles.append(prof)
    if not profiles:
        raise ValueError("At least one build profile must be specified")

    pkgs = sorted({p.strip() for p in (bundled_packages or []) if p.strip()})
    return {
        "schemaVersion": 2,
        "latestStableJulia": "1.13.6",
        "upcomingPrereleaseJulia": "1.14.0-rc2",
        "bundledPackages": pkgs,
        "defaultPackageServer": server_url,
        "trimLevels": TRIM_LEVELS,
        "profiles": profiles,
    }


def to_github_matrix(matrix: dict) -> dict:
    return {
        "include": [
            {
                "id": p["id"],
                "spec": p["spec"],
                "backend": p["backend"],
                "juliaVersion": p["juliaVersion"],
                "trim": p["trim"],
                "optimize": p["optimize"],
                "abiHash": p["abiHash"],
                "substrateMode": p["substrateMode"],
                "needsJulia": p["backend"] != "legacy-keno",
                "needsBinaryen": p["backend"] in {"wasmgc", "wasmtarget"},
            }
            for p in matrix["profiles"]
        ]
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--profiles", default=DEFAULT_PROFILES)
    parser.add_argument("--bundled-packages", default="")
    parser.add_argument("--default-pkg-server", default="")
    parser.add_argument("--whisk-build-substrate", action="store_true")
    parser.add_argument("--out-json", type=Path, required=True)
    parser.add_argument("--github-matrix", type=Path, default=None)
    args = parser.parse_args()

    matrix = resolve_matrix(
        profile_specs=[s.strip() for s in args.profiles.split(",") if s.strip()],
        bundled_packages=args.bundled_packages.split(),
        default_pkg_server=args.default_pkg_server,
        whisk_build_substrate=args.whisk_build_substrate,
    )
    args.out_json.parent.mkdir(parents=True, exist_ok=True)
    args.out_json.write_text(json.dumps(matrix, indent=2) + "\n", encoding="utf-8")
    if args.github_matrix:
        args.github_matrix.parent.mkdir(parents=True, exist_ok=True)
        args.github_matrix.write_text(json.dumps(to_github_matrix(matrix)) + "\n", encoding="utf-8")
    print(f"Resolved {len(matrix['profiles'])} julia-wasm profile(s): {[p['spec'] for p in matrix['profiles']]}")


if __name__ == "__main__":
    main()
