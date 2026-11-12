#!/usr/bin/env python3
"""Convert a bare-metal RV32 ELF into sparse word-hex for Verilator / ISS.

Supports multiple @addr blocks (one per PT_LOAD), BSS zero-fill via p_memsz,
--region range checks, --split per-region outputs, and --blob addr=file merges.
"""

from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path

RESET_PC = 0xAAAAA000


def load_bin(path: Path) -> bytes:
    return path.read_bytes()


def load_elf_segments(path: Path) -> list[tuple[int, bytes]]:
    """Return [(vaddr, bytes including BSS zero-fill), ...] for PT_LOAD."""
    data = path.read_bytes()
    if data[:4] != b"\x7fELF":
        raise SystemExit(f"not an ELF: {path}")
    if data[4] != 1:
        raise SystemExit("only ELF32 supported")
    e_phoff = struct.unpack_from("<I", data, 28)[0]
    e_phentsize = struct.unpack_from("<H", data, 42)[0]
    e_phnum = struct.unpack_from("<H", data, 44)[0]
    segs: list[tuple[int, bytes]] = []
    for i in range(e_phnum):
        off = e_phoff + i * e_phentsize
        p_type, p_offset, p_vaddr, _p_paddr, p_filesz, p_memsz, _p_flags, _p_align = (
            struct.unpack_from("<IIIIIIII", data, off)
        )
        if p_type != 1:  # PT_LOAD
            continue
        chunk = bytearray(data[p_offset : p_offset + p_filesz])
        if p_memsz > p_filesz:
            chunk.extend(b"\x00" * (p_memsz - p_filesz))
        segs.append((p_vaddr, bytes(chunk)))
    if not segs:
        raise SystemExit("no PT_LOAD segments")
    return segs


def parse_regions(specs: list[str]) -> list[tuple[str, int, int]]:
    regions = []
    for spec in specs:
        parts = spec.split(":")
        if len(parts) != 3:
            raise SystemExit(f"bad --region {spec!r}; want name:base:size")
        name, base_s, size_s = parts
        regions.append((name, int(base_s, 0), int(size_s, 0)))
    return regions


def parse_blobs(specs: list[str]) -> list[tuple[int, bytes]]:
    blobs = []
    for spec in specs:
        if "=" not in spec:
            raise SystemExit(f"bad --blob {spec!r}; want addr=file")
        addr_s, path_s = spec.split("=", 1)
        addr = int(addr_s, 0)
        data = Path(path_s).read_bytes()
        blobs.append((addr, data))
    return blobs


def check_regions(
    segments: list[tuple[int, bytes]], regions: list[tuple[str, int, int]]
) -> None:
    if not regions:
        return
    for vaddr, blob in segments:
        end = vaddr + len(blob)
        ok = False
        for name, base, size in regions:
            if vaddr >= base and end <= base + size:
                ok = True
                break
        if not ok:
            raise SystemExit(
                f"segment [{vaddr:#x},{end:#x}) outside declared --region bounds"
            )


def merge_into(
    mem: dict[int, int], base: int, blob: bytes, regions: list[tuple[str, int, int]]
) -> None:
    end = base + len(blob)
    if regions:
        ok = any(base >= b and end <= b + s for _, b, s in regions)
        if not ok:
            raise SystemExit(f"blob [{base:#x},{end:#x}) outside --region bounds")
    for i, b in enumerate(blob):
        mem[base + i] = b


def segments_to_mem(segments: list[tuple[int, bytes]]) -> dict[int, int]:
    mem: dict[int, int] = {}
    for vaddr, blob in segments:
        for i, b in enumerate(blob):
            mem[vaddr + i] = b
    return mem


def write_hex_from_mem(path: Path, mem: dict[int, int]) -> int:
    """Sparse word-oriented LE hex: one @addr block per contiguous run."""
    if not mem:
        path.write_text("")
        return 0
    addrs = sorted(mem)
    lines: list[str] = []
    run_start = None
    run_bytes = bytearray()

    def flush() -> None:
        nonlocal run_start, run_bytes
        if run_start is None:
            return
        # pad to word
        while len(run_bytes) % 4:
            run_bytes.append(0)
        lines.append(f"@{run_start:08x}")
        for i in range(0, len(run_bytes), 4):
            word = struct.unpack_from("<I", run_bytes, i)[0]
            lines.append(f"{word:08x}")
        run_start = None
        run_bytes = bytearray()

    prev = None
    for a in addrs:
        if run_start is None:
            run_start = a
            run_bytes.append(mem[a])
        elif prev is not None and a == prev + 1:
            run_bytes.append(mem[a])
        else:
            flush()
            run_start = a
            run_bytes.append(mem[a])
        prev = a
    flush()
    path.write_text("\n".join(lines) + "\n")
    return len(addrs)


def write_region_hex(
    out_dir: Path, stem: str, mem: dict[int, int], regions: list[tuple[str, int, int]]
) -> None:
    for name, base, size in regions:
        sub = {a: mem[a] for a in mem if base <= a < base + size}
        write_hex_from_mem(out_dir / f"{stem}_{name}.hex", sub)


def build_rx_blob(frames_bin: bytes) -> bytes:
    """u32 LE count + frames.bin contents."""
    data = frames_bin
    count = 0
    i = 0
    while i + 2 <= len(data):
        ln = data[i] | (data[i + 1] << 8)
        i += 2 + ln
        count += 1
    return struct.pack("<I", count) + data


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("input")
    ap.add_argument("-o", "--output", required=True)
    ap.add_argument("--base", default=None, help="override base for .bin inputs")
    ap.add_argument(
        "--region",
        action="append",
        default=[],
        help="name:base:size (repeatable); reject out-of-range bytes",
    )
    ap.add_argument(
        "--split",
        action="store_true",
        help="also write <stem>_<region>.hex per --region",
    )
    ap.add_argument(
        "--blob",
        action="append",
        default=[],
        help="addr=file to merge (raw bytes). Use rx_frames helpers via Makefile.",
    )
    ap.add_argument(
        "--frames",
        type=Path,
        help="frames.bin; merges u32 count + contents at --rx-addr",
    )
    ap.add_argument(
        "--rx-addr",
        default="0xaaaad000",
        help="byte address for --frames (default cache .rx_frames)",
    )
    args = ap.parse_args()

    regions = parse_regions(args.region)
    inp = Path(args.input)
    if inp.suffix == ".bin":
        base = int(args.base, 0) if args.base else RESET_PC
        segments = [(base, load_bin(inp))]
    else:
        segments = load_elf_segments(inp)

    check_regions(segments, regions)
    mem = segments_to_mem(segments)

    for addr, blob in parse_blobs(args.blob):
        merge_into(mem, addr, blob, regions)

    if args.frames:
        rx = build_rx_blob(args.frames.read_bytes())
        merge_into(mem, int(args.rx_addr, 0), rx, regions)

    out = Path(args.output)
    nbytes = write_hex_from_mem(out, mem)
    print(f"wrote {nbytes} bytes sparse -> {out}")

    if args.split:
        if not regions:
            raise SystemExit("--split requires --region")
        write_region_hex(out.parent, out.stem, mem, regions)
        print(f"split {len(regions)} region hex files next to {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
