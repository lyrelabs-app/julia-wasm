#!/usr/bin/env python3
"""Export multi-profile julia-wasm bundle + package/julia-lock.json + package/catalog.json + SHA-256 runtime-assets.json."""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
from pathlib import Path


def sha256_file(path: Path) -> tuple[int, str]:
    h = hashlib.sha256()
    total = 0
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            h.update(chunk)
            total += len(chunk)
    return total, h.hexdigest()


def pack_assets(stage_dir: Path, matrix_json: Path, out_dir: Path) -> dict:
    out_dir.mkdir(parents=True, exist_ok=True)
    # Preserve out_dir inode (Docker bind-mount safe, matching xoctave-wasm/scripts/pack-assets.py)
    for child in out_dir.iterdir():
        if child.is_dir() and not child.is_symlink():
            shutil.rmtree(child)
        else:
            child.unlink()

    pkg_dir = out_dir / "package"
    pkg_dir.mkdir(parents=True, exist_ok=True)

    matrix = json.loads(matrix_json.read_text(encoding="utf-8"))
    copied_rel: list[str] = []
    catalog_profiles: list[dict] = []

    for prof in matrix["profiles"]:
        pid = prof["id"]
        src_dir = stage_dir / pid
        dest_dir = pkg_dir / "profiles" / pid
        dest_dir.mkdir(parents=True, exist_ok=True)

        prof_files = {}
        prof_bytes = 0
        meta_override = {}
        if src_dir.is_dir():
            for src in sorted(src_dir.rglob("*")):
                if not src.is_file():
                    continue
                if src.suffix not in {".wasm", ".js", ".mjs", ".json", ".data", ".tar", ".txt"}:
                    continue
                rel = src.relative_to(src_dir)
                dest = dest_dir / rel
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(src, dest)
                rel_pkg = f"package/profiles/{pid}/{rel.as_posix()}"
                copied_rel.append(rel_pkg)
                nbytes, digest = sha256_file(dest)
                prof_bytes += nbytes
                prof_files[rel.as_posix()] = {"bytes": nbytes, "hash": digest}
                if rel.as_posix() == "profile-meta.json":
                    meta_override = json.loads(dest.read_text(encoding="utf-8"))

        catalog_profiles.append({
            **prof,
            "basePath": f"profiles/{pid}",
            "entrypoint": meta_override.get("entrypoint", ""),
            "loaderJs": meta_override.get("loaderJs", ""),
            "mirroredLocally": meta_override.get("mirroredLocally", True),
            "remoteMirrorUrl": meta_override.get("remoteMirrorUrl", ""),
            "totalBytes": prof_bytes,
            "files": prof_files,
        })

    primary = catalog_profiles[0]
    julia_ver = primary["juliaVersion"]
    bundle_ver = f"{julia_ver}-wasm1"

    catalog = {
        "schemaVersion": 2,
        "latestStableJulia": matrix.get("latestStableJulia") or julia_ver,
        "upcomingPrereleaseJulia": matrix.get("upcomingPrereleaseJulia", "1.14.0-rc2"),
        "defaultPackageServer": matrix.get("defaultPackageServer", ""),
        "bundledPackages": matrix.get("bundledPackages", []),
        "trimLevels": matrix.get("trimLevels", {}),
        "profiles": catalog_profiles,
    }
    (pkg_dir / "catalog.json").write_text(json.dumps(catalog, indent=2) + "\n", encoding="utf-8")
    copied_rel.append("package/catalog.json")

    # Lockfile matching xoctave-wasm's package/octave-lock.json schema style
    lock = {
        "info": {
            "julia": julia_ver,
            "primaryBackend": primary["backend"],
            "profileCount": len(catalog_profiles),
            "wasmBundleVersion": bundle_ver,
            "defaultPackageServer": catalog["defaultPackageServer"],
        },
        "bundledPackages": catalog["bundledPackages"],
        "profiles": {
            p["id"]: {
                "backend": p["backend"],
                "compiler": p["compiler"],
                "juliaVersion": p["juliaVersion"],
                "trim": p["trim"],
                "optimize": p["optimize"],
                "abiHash": p["abiHash"],
                "totalBytes": p["totalBytes"],
                "license": "MIT",
            }
            for p in catalog_profiles
        },
    }
    (pkg_dir / "julia-lock.json").write_text(json.dumps(lock, indent=2) + "\n", encoding="utf-8")
    copied_rel.append("package/julia-lock.json")

    files_manifest = {}
    total_bytes = 0
    for rel_str in sorted(set(copied_rel)):
        nbytes, digest = sha256_file(out_dir / rel_str)
        total_bytes += nbytes
        files_manifest[rel_str] = {"bytes": nbytes, "hash": digest}

    manifest = {
        "version": bundle_ver,
        "juliaVersion": julia_ver,
        "profileCount": len(catalog_profiles),
        "defaultPackageServer": catalog["defaultPackageServer"],
        "totalBytes": total_bytes,
        "fileCount": len(files_manifest),
        "files": files_manifest,
    }
    (out_dir / "runtime-assets.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(
        f"Packed julia-wasm {julia_ver} bundle ({len(catalog_profiles)} profiles): "
        f"{manifest['fileCount']} files, {total_bytes / (1024 * 1024):.2f} MiB"
    )
    return manifest


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--stage-dir", required=True, type=Path)
    parser.add_argument("--matrix-json", required=True, type=Path)
    parser.add_argument("--out-dir", required=True, type=Path)
    args = parser.parse_args()
    pack_assets(args.stage_dir, args.matrix_json, args.out_dir)


if __name__ == "__main__":
    main()
