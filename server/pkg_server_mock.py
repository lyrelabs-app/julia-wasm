#!/usr/bin/env python3
"""Multi-ABI mock variable package server implementing v2 protocol for local dev & CI."""
from __future__ import annotations

import argparse
import hashlib
import http.server
import json
import re
import socketserver
from pathlib import Path

PKG_RE = re.compile(r"^[A-Za-z][A-Za-z0-9_]{0,63}$")


def encode_uleb(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            break
    return bytes(out)


def encode_name(s: str) -> bytes:
    raw = s.encode("utf-8")
    return encode_uleb(len(raw)) + raw


def make_section(sec_id: int, payload: bytes) -> bytes:
    return bytes([sec_id]) + encode_uleb(len(payload)) + payload


def synthesize_side_module_wasm(pkg_name: str) -> bytes:
    type_sec = make_section(1, encode_uleb(1) + b"\x60\x00\x01\x7f")
    func_sec = make_section(3, encode_uleb(1) + encode_uleb(0))
    export_sec = make_section(7, encode_uleb(1) + encode_name(f"__pkg_init_{pkg_name}") + b"\x00" + encode_uleb(0))
    body = b"\x00\x41\x00\x0b"
    code_sec = make_section(10, encode_uleb(1) + encode_uleb(len(body)) + body)
    return b"\x00asm\x01\x00\x00\x00" + type_sec + func_sec + export_sec + code_sec


class ReusableTCPServer(socketserver.TCPServer):
    allow_reuse_address = True


def make_handler(profiles: list[dict], auth_token: str = "", allowlist: set[str] | None = None):
    by_abi = {p["abiHash"]: p for p in profiles if p.get("supportsDynamicPkgServer", True)}
    artifacts: dict[str, bytes] = {}
    catalog: dict[str, dict] = {}
    allow = allowlist or set()

    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def _send(self, status: int, body: bytes, content_type: str = "application/json"):
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
            self.send_header("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Julia-ABI")
            self.send_header("Cross-Origin-Resource-Policy", "cross-origin")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            self.wfile.write(body)

        def _authorized(self) -> bool:
            return not auth_token or self.headers.get("Authorization", "") == f"Bearer {auth_token}"

        def do_OPTIONS(self):
            self._send(204, b"", "text/plain")

        def do_GET(self):
            path = self.path.split("?", 1)[0]
            if path == "/v1/info":
                return self._send(200, json.dumps({
                    "service": "julia-wasm-pkg-server-mock",
                    "protocolVersion": 2,
                    "authRequired": bool(auth_token),
                    "allowlist": sorted(allow),
                    "profiles": list(by_abi.values()),
                    "cachedCount": len(catalog),
                }).encode("utf-8"))
            if not self._authorized():
                return self._send(401, json.dumps({"error": "Unauthorized"}).encode("utf-8"))
            if path.startswith("/v1/artifacts/"):
                fname = Path(path).name
                if fname in artifacts:
                    return self._send(200, artifacts[fname], "application/wasm")
                return self._send(404, json.dumps({"error": "Not found"}).encode("utf-8"))
            return self._send(404, json.dumps({"error": "Not found"}).encode("utf-8"))

        def do_POST(self):
            path = self.path.split("?", 1)[0]
            if not self._authorized():
                return self._send(401, json.dumps({"error": "Unauthorized"}).encode("utf-8"))
            if path != "/v1/packages/compile":
                return self._send(404, json.dumps({"error": "Not found"}).encode("utf-8"))

            abi = self.headers.get("X-Julia-ABI", "")
            if abi not in by_abi:
                return self._send(409, json.dumps({
                    "error": "Unsupported ABI hash",
                    "clientAbi": abi,
                    "supportedAbis": sorted(by_abi.keys()),
                }).encode("utf-8"))

            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads((self.rfile.read(length) if length else b"{}").decode("utf-8"))
            name = str(body.get("name", "")).strip()
            version = str(body.get("version", "")).strip() or "1.0.0"
            if not PKG_RE.fullmatch(name):
                return self._send(400, json.dumps({"error": "Invalid package name"}).encode("utf-8"))
            if allow and name not in allow:
                return self._send(403, json.dumps({"error": "Package not allowlisted"}).encode("utf-8"))

            prof = by_abi[abi]
            fname = f"{name}-{version}-{abi}.wasm"
            wbytes = synthesize_side_module_wasm(name)
            digest = hashlib.sha256(wbytes).hexdigest()
            artifacts[fname] = wbytes
            meta = {
                "name": name,
                "version": version,
                "backend": prof["backend"],
                "juliaVersion": prof["juliaVersion"],
                "trim": prof["trim"],
                "abiHash": abi,
                "file": fname,
                "artifactUrl": f"/v1/artifacts/{fname}",
                "bytes": len(wbytes),
                "sha256": digest,
            }
            catalog[fname] = meta
            return self._send(200, json.dumps(meta).encode("utf-8"))

    return Handler


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--catalog", type=Path, default=None)
    parser.add_argument("--auth-token", default="")
    parser.add_argument("--allowlist", default="")
    args = parser.parse_args()

    if args.catalog and args.catalog.is_file():
        profiles = json.loads(args.catalog.read_text(encoding="utf-8")).get("profiles", [])
    else:
        profiles = [
            {"id": "wasmgc-1_13_6-safe-Oz", "backend": "wasmgc", "juliaVersion": "1.13.6", "trim": "safe", "abiHash": "mockwasmgc136000", "supportsDynamicPkgServer": True},
            {"id": "whisk-1_13_4-full-compiler-O2", "backend": "whisk", "juliaVersion": "1.13.4", "trim": "full-compiler", "abiHash": "mockwhisk1340000", "supportsDynamicPkgServer": True},
        ]
    allow = {s.strip() for s in args.allowlist.split(",") if s.strip()}
    with ReusableTCPServer((args.host, args.port), make_handler(profiles, args.auth_token, allow)) as httpd:
        print(f"Serving julia-wasm mock package server at http://{args.host}:{args.port} ({len(profiles)} profiles)", flush=True)
        httpd.serve_forever()


if __name__ == "__main__":
    main()
