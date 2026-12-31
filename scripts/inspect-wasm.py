#!/usr/bin/env python3
"""Inspect compiled Julia .wasm binaries (wasm32/wasm64 memory64, exports, dylink.0, exception tags)."""
from __future__ import annotations

import argparse
import json
from pathlib import Path

SECTION_NAMES = {
    0: "custom", 1: "type", 2: "import", 3: "function", 4: "table",
    5: "memory", 6: "global", 7: "export", 8: "start", 9: "element",
    10: "code", 11: "data", 12: "datacount", 13: "tag",
}


def read_uleb(data: bytes, offset: int) -> tuple[int, int]:
    value = shift = 0
    while offset < len(data):
        byte = data[offset]
        offset += 1
        value |= (byte & 0x7F) << shift
        if not (byte & 0x80):
            return value, offset
        shift += 7
        if shift > 64:
            break
    raise ValueError("Invalid WASM unsigned LEB128 value")


def read_name(data: bytes, offset: int) -> tuple[str, int]:
    size, offset = read_uleb(data, offset)
    end = offset + size
    if end > len(data):
        raise ValueError("Truncated WASM name")
    return data[offset:end].decode("utf-8"), end


def read_exports(payload: bytes) -> list[str]:
    if not payload:
        return []
    count, offset = read_uleb(payload, 0)
    names: list[str] = []
    for _ in range(count):
        name, offset = read_name(payload, offset)
        offset += 1
        _, offset = read_uleb(payload, offset)
        names.append(name)
    return names


def detect_memory64(payload: bytes) -> bool:
    if not payload:
        return False
    count, offset = read_uleb(payload, 0)
    for _ in range(count):
        if offset >= len(payload):
            break
        flags = payload[offset]
        offset += 1
        if flags & 0x04:
            return True
        _, offset = read_uleb(payload, offset)
        if flags & 0x01:
            _, offset = read_uleb(payload, offset)
    return False


def read_dylink_needed(payload: bytes) -> list[str]:
    offset = 0
    while offset < len(payload):
        kind = payload[offset]
        length, start = read_uleb(payload, offset + 1)
        offset = start + length
        if kind == 2:
            chunk = payload[start:offset]
            count, sub_off = read_uleb(chunk, 0)
            needed: list[str] = []
            for _ in range(count):
                name, sub_off = read_name(chunk, sub_off)
                needed.append(name)
            return needed
    return []


def inspect_wasm_file(path: Path) -> dict:
    data = path.read_bytes()
    if len(data) < 8 or data[:8] != b"\0asm\x01\0\0\0":
        raise ValueError(f"Not a valid WebAssembly binary: {path}")

    exports: list[str] = []
    dylink_needed: list[str] = []
    uses_memory64 = False
    uses_exceptions = False

    pos = 8
    while pos < len(data):
        sec_id = data[pos]
        size, start = read_uleb(data, pos + 1)
        pos = start + size
        if pos > len(data):
            raise ValueError(f"Truncated WASM section {sec_id} in {path}")
        payload = data[start:pos]
        if sec_id == 0:
            cname, c_off = read_name(payload, 0)
            if cname == "dylink.0":
                dylink_needed = read_dylink_needed(payload[c_off:])
        elif sec_id == 5:
            uses_memory64 = detect_memory64(payload)
        elif sec_id == 7:
            exports = read_exports(payload)
        elif sec_id == 13:
            uses_exceptions = True

    return {
        "file": path.name,
        "bytes": len(data),
        "usesMemory64": uses_memory64,
        "usesExceptions": uses_exceptions,
        "exports": exports,
        "dylinkNeeded": dylink_needed,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("wasm_dir", type=Path)
    parser.add_argument("--out-json", type=Path, default=None)
    args = parser.parse_args()
    wasm_files = sorted(args.wasm_dir.rglob("*.wasm"))
    report = [inspect_wasm_file(p) for p in wasm_files]
    if args.out_json:
        args.out_json.parent.mkdir(parents=True, exist_ok=True)
        args.out_json.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    for entry in report:
        print(f"Verified {entry['file']} ({entry['bytes']} B, memory64={entry['usesMemory64']}) exports={entry['exports']}")


if __name__ == "__main__":
    main()
