#!/usr/bin/env python3
"""Convert a bare-metal RV32 ELF or .bin into a word-hex image for Verilator."""

from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path

RESET_PC = 0xAAAAA000


def load_bin(path: Path) -> bytes:
    return path.read_bytes()


def load_elf_text(path: Path) -> tuple[int, bytes]:
    data = path.read_bytes()
    if data[:4] != b"\x7fELF":
        raise SystemExit(f"not an ELF: {path}")
    ei_class = data[4]
    if ei_class != 1:
        raise SystemExit("only ELF32 supported")
    e_phoff = struct.unpack_from("<I", data, 28)[0]
    e_phentsize = struct.unpack_from("<H", data, 42)[0]
    e_phnum = struct.unpack_from("<H", data, 44)[0]
    mem: dict[int, int] = {}
    base = None
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type, p_offset, p_vaddr, _p_paddr, p_filesz, p_memsz, _p_flags, _p_align = struct.unpack_from(
            "<IIIIIIII", data, off
        )
        if p_type != 1:  # PT_LOAD
            continue
        if base is None:
            base = p_vaddr
        chunk = data[p_offset : p_offset + p_filesz]
        for j, b in enumerate(chunk):
            mem[p_vaddr + j] = b
        for j in range(p_filesz, p_memsz):
            mem[p_vaddr + j] = 0
    if not mem:
        raise SystemExit("no PT_LOAD segments")
    lo = min(mem)
    hi = max(mem) + 1
    blob = bytes(mem.get(a, 0) for a in range(lo, hi))
    return lo, blob


def write_hex(path: Path, blob: bytes, base: int) -> None:
    # word-oriented little-endian hex, one word per line, starting at base
    lines = [f"@{base:08x}"]
    # pad to 4
    if len(blob) % 4:
        blob = blob + b"\x00" * (4 - len(blob) % 4)
    for i in range(0, len(blob), 4):
        word = struct.unpack_from("<I", blob, i)[0]
        lines.append(f"{word:08x}")
    path.write_text("\n".join(lines) + "\n")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("input")
    ap.add_argument("-o", "--output", required=True)
    ap.add_argument("--base", default=None)
    args = ap.parse_args()
    inp = Path(args.input)
    if inp.suffix == ".bin":
        base = int(args.base, 0) if args.base else RESET_PC
        blob = load_bin(inp)
    else:
        base, blob = load_elf_text(inp)
        if args.base:
            base = int(args.base, 0)
    write_hex(Path(args.output), blob, base)
    print(f"wrote {len(blob)} bytes at {base:#x} -> {args.output}")


if __name__ == "__main__":
    main()
