#!/usr/bin/env python3
"""Unit & integration tests for scripts/pack-assets.py, scripts/resolve-packages.py, scripts/inspect-wasm.py, workflow & variable package server."""
import hashlib
import importlib.util
import json
import tempfile
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def load_module(name: str, rel_path: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / rel_path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


packer = load_module("pack_assets", "scripts/pack-assets.py")
resolver = load_module("resolve_packages", "scripts/resolve-packages.py")
inspector = load_module("inspect_wasm", "scripts/inspect-wasm.py")
mock_srv = load_module("pkg_server_mock", "server/pkg_server_mock.py")


class BuildScriptsTests(unittest.TestCase):
    def test_resolves_multi_backend_multi_version_and_trim_sizes(self):
        matrix = resolver.resolve_matrix(
            [
                "wasmgc:1.13.6:safe:Oz",
                "wasmtarget:1.14.0-rc2:unsafe-warn:O3",
                "whisk:1.13.4:safe:O3",
                "whisk:1.13.4:full-compiler:O2",
                "whisk:1.13.6:full-compiler:O2",
                "legacy-keno:1.3.0-wasm:no:O2",
            ],
            bundled_packages=["StaticArrays"],
            whisk_build_substrate=True,
        )
        self.assertEqual(matrix["latestStableJulia"], "1.13.6")
        self.assertEqual(len(matrix["profiles"]), 6)
        by_spec = {p["spec"]: p for p in matrix["profiles"]}
        self.assertEqual(by_spec["wasmgc:1.13.6:safe:Oz"]["trimFlag"], "--trim=safe")
        self.assertEqual(by_spec["whisk:1.13.6:full-compiler:O2"]["substrateMode"], "source-substrate-enabled")
        self.assertFalse(by_spec["legacy-keno:1.3.0-wasm:no:O2"]["supportsDynamicPkgServer"])

    def test_rejects_invalid_trim_for_compact_wasmgc(self):
        with self.assertRaises(ValueError):
            resolver.resolve_matrix(["wasmgc:1.13.6:full-compiler:Oz"])

    def test_inspects_wasm64_memory_exports_and_exceptions(self):
        mem64 = mock_srv.make_section(5, mock_srv.encode_uleb(1) + b"\x04" + mock_srv.encode_uleb(1))
        exp = mock_srv.make_section(
            7, mock_srv.encode_uleb(1) + mock_srv.encode_name("wasm_smoke") + b"\x00" + mock_srv.encode_uleb(0)
        )
        tag = mock_srv.make_section(13, mock_srv.encode_uleb(0))
        with tempfile.TemporaryDirectory() as tmp:
            wf = Path(tmp) / "kernel.wasm"
            wf.write_bytes(b"\x00asm\x01\x00\x00\x00" + mem64 + exp + tag)
            rep = inspector.inspect_wasm_file(wf)
            self.assertTrue(rep["usesMemory64"])
            self.assertTrue(rep["usesExceptions"])
            self.assertEqual(rep["exports"], ["wasm_smoke"])

    def test_packs_manifest_lock_catalog_preserves_inode_and_routes_multi_abi_server(self):
        matrix = resolver.resolve_matrix([
            "wasmgc:1.13.6:safe:Oz",
            "whisk:1.13.4:full-compiler:O2",
            "legacy-keno:1.3.0-wasm:no:O2",
        ])
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            mjson = base / "resolved-packages.json"
            mjson.write_text(json.dumps(matrix), encoding="utf-8")

            stage = base / "staged-profiles"
            for p in matrix["profiles"]:
                pdir = stage / p["id"]
                pdir.mkdir(parents=True)
                wb = mock_srv.synthesize_side_module_wasm(p["backend"].replace("-", "_"))
                (pdir / "01_linear_algebra.wasm").write_bytes(wb)
                (pdir / "profile-meta.json").write_text(
                    json.dumps({"entrypoint": "01_linear_algebra.wasm", "mirroredLocally": True}),
                    encoding="utf-8",
                )

            out_dir = base / "dist-wasm"
            out_dir.mkdir()
            (out_dir / "stale.txt").write_text("old", encoding="utf-8")
            inode_before = out_dir.stat().st_ino

            manifest = packer.pack_assets(stage, mjson, out_dir)
            self.assertEqual(out_dir.stat().st_ino, inode_before)
            self.assertFalse((out_dir / "stale.txt").exists())
            self.assertEqual(manifest["juliaVersion"], "1.13.6")
            self.assertEqual(manifest["version"], "1.13.6-wasm1")
            self.assertIn("package/julia-lock.json", manifest["files"])
            self.assertIn("package/catalog.json", manifest["files"])

            catalog = json.loads((out_dir / "package/catalog.json").read_text(encoding="utf-8"))
            handler = mock_srv.make_handler(catalog["profiles"], auth_token="tok", allowlist={"StaticArrays"})
            srv = mock_srv.ReusableTCPServer(("127.0.0.1", 0), handler)
            port = srv.server_address[1]
            t = threading.Thread(target=srv.serve_forever, daemon=True)
            t.start()
            base_url = f"http://127.0.0.1:{port}"
            try:
                with urllib.request.urlopen(f"{base_url}/v1/info", timeout=5) as resp:
                    self.assertEqual(resp.headers.get("Cross-Origin-Resource-Policy"), "cross-origin")
                    info = json.loads(resp.read().decode("utf-8"))
                    self.assertEqual(len(info["profiles"]), 2)

                for prof in catalog["profiles"]:
                    req = urllib.request.Request(
                        f"{base_url}/v1/packages/compile",
                        data=json.dumps({"name": "StaticArrays"}).encode("utf-8"),
                        headers={
                            "Content-Type": "application/json",
                            "Authorization": "Bearer tok",
                            "X-Julia-ABI": prof["abiHash"],
                        },
                        method="POST",
                    )
                    if not prof["supportsDynamicPkgServer"]:
                        with self.assertRaises(urllib.error.HTTPError) as ctx:
                            urllib.request.urlopen(req, timeout=5)
                        self.assertEqual(ctx.exception.code, 409)
                    else:
                        with urllib.request.urlopen(req, timeout=5) as resp:
                            meta = json.loads(resp.read().decode("utf-8"))
                            self.assertEqual(meta["backend"], prof["backend"])
                            self.assertEqual(meta["juliaVersion"], prof["juliaVersion"])
                        bin_req = urllib.request.Request(
                            f"{base_url}{meta['artifactUrl']}",
                            headers={"Authorization": "Bearer tok"},
                        )
                        with urllib.request.urlopen(bin_req, timeout=5) as bresp:
                            wb = bresp.read()
                            self.assertEqual(hashlib.sha256(wb).hexdigest(), meta["sha256"])
            finally:
                srv.shutdown()
                srv.server_close()

    def test_github_actions_matrix_workflow_and_verified_action_versions(self):
        matrix = resolver.resolve_matrix([s.strip() for s in resolver.DEFAULT_PROFILES.split(",")])
        gh = resolver.to_github_matrix(matrix)
        self.assertEqual([p["spec"] for p in gh["include"]], resolver.DEFAULT_PROFILES.split(","))
        self.assertEqual({p["backend"] for p in gh["include"]}, {"wasmgc", "whisk", "legacy-keno"})
        wf_text = (ROOT / ".github/workflows/build-and-deploy.yml").read_text(encoding="utf-8")
        for needle in (
            "actions/checkout@v7",
            "actions/cache@v6",
            "actions/setup-node@v6",
            "actions/upload-artifact@v7",
            "actions/download-artifact@v8",
            "actions/upload-pages-artifact@v5",
            "actions/deploy-pages@v5",
            "julia-actions/setup-julia@v3",
            "softprops/action-gh-release@v3",
            "scripts/resolve-packages.py",
            "scripts/verify-node.mjs",
            "tests/browser-smoke.mjs",
        ):
            self.assertIn(needle, wf_text)


    def test_texlyre_example_structure_sdk_and_banner_theme(self):
        for rel in (
            "src/index.js",
            "src/runner.js",
            "src/engines.js",
            "src/catalog.js",
            "src/pkg-client.js",
            "src/worker.js",
            "example/github-pages-example/index.html",
            "example/github-pages-example/styles.css",
            "example/github-pages-example/app.js",
            "example/github-pages-example/package.json",
            "scripts/download-assets.mjs",
        ):
            self.assertTrue((ROOT / rel).is_file(), f"Missing {rel}")
        css = (ROOT / "example/github-pages-example/styles.css").read_text(encoding="utf-8")
        self.assertIn("#6d28d9", css)


if __name__ == "__main__":
    unittest.main()
