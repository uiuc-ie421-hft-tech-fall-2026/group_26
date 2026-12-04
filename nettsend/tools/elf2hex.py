#!/usr/bin/env python3
"""Convert an RV32 image to flat bus-addressed hex or two TCM RAM images."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from pathlib import Path
import struct

ROOT = Path(__file__).resolve().parents[1]
RESET_PC = 0xAAAAA000
ITCM_BYTES = 16 * 1024
DTCM_BASE = 0xAAAB0000
DTCM_BYTES = 32 * 1024
PACKET_BASE = DTCM_BASE + 0x7000
PACKET_BYTES = 52
STACK_BOTTOM = DTCM_BASE + 0x7800
MAX_FLAT_BYTES = 64 * 1024 * 1024


@dataclass(frozen=True)
class Segment:
    address: int
    physical: int
    contents: bytes
    size: int
    flags: int


def read_elf(path: Path) -> tuple[int, list[Segment]]:
    blob = path.read_bytes()
    if len(blob) < 52 or blob[:7] != b"\x7fELF\x01\x01\x01":
        raise ValueError("expected a little-endian ELF32 image")
    kind, machine, version, entry, phoff, _, _, ehsize, phsize, count, *_ = struct.unpack_from(
        "<HHIIIIIHHHHHH", blob, 16
    )
    if kind != 2 or machine != 243 or version != 1 or ehsize != 52:
        raise ValueError("expected an RV32 executable")
    if phsize != 32 or phoff < ehsize or phoff + phsize * count > len(blob):
        raise ValueError("invalid ELF program-header table")

    segments = []
    for n in range(count):
        kind, offset, address, physical, file_size, size, flags, alignment = struct.unpack_from(
            "<8I", blob, phoff + n * phsize
        )
        if kind != 1:
            continue
        if file_size > size or offset + file_size > len(blob) or address + size > 1 << 32:
            raise ValueError("invalid PT_LOAD bounds")
        if alignment > 1 and (alignment & (alignment - 1) or (address - offset) % alignment):
            raise ValueError("invalid PT_LOAD alignment")
        if size:
            segments.append(Segment(address, physical, blob[offset:offset + file_size], size, flags))

    segments.sort(key=lambda segment: segment.address)
    if not segments:
        raise ValueError("no nonempty PT_LOAD segments")
    for left, right in zip(segments, segments[1:]):
        if left.address + left.size > right.address:
            raise ValueError("overlapping PT_LOAD segments")
    return entry, segments


def write_hex(path: Path, blob: bytes, base: int) -> None:
    blob = bytes(blob) + bytes(-len(blob) % 4)
    lines = [f"@{base:08x}\n"]
    lines.extend(f"{word:08x}\n" for (word,) in struct.iter_unpack("<I", blob))
    path.write_text("".join(lines))


def tcm_images(path: Path, packet: bytes | None = None) -> tuple[bytearray, bytearray]:
    """Validate ELF segments and return zero-filled RAM images indexed from each bank."""
    entry, segments = read_elf(path)
    if entry != RESET_PC:
        raise ValueError(f"TCM entry point must be {RESET_PC:#010x}")

    itcm, dtcm = bytearray(ITCM_BYTES), bytearray(DTCM_BYTES)
    entry_loaded = False
    for segment in segments:
        start, end = segment.address, segment.address + segment.size
        if segment.physical != start:
            raise ValueError(f"PT_LOAD at {start:#x} has different physical and virtual addresses")
        if RESET_PC <= start and end <= RESET_PC + ITCM_BYTES:
            if segment.flags != 5:
                raise ValueError("ITCM PT_LOAD must be read-execute")
            if start <= entry and entry + 4 <= start + len(segment.contents):
                entry_loaded = True
            bank, offset = itcm, start - RESET_PC
        elif DTCM_BASE <= start and end <= PACKET_BASE:
            if segment.flags not in (4, 6):
                raise ValueError("DTCM PT_LOAD must be read-only or read-write")
            bank, offset = dtcm, start - DTCM_BASE
        else:
            raise ValueError(f"PT_LOAD [{start:#x}, {end:#x}) falls outside linkable TCM")
        bank[offset:offset + len(segment.contents)] = segment.contents

    if not entry_loaded:
        raise ValueError("no file-backed instruction at the TCM entry point")
    if packet is not None:
        if len(packet) != PACKET_BYTES:
            raise ValueError(f"ordinary-load baseline expects a {PACKET_BYTES}-byte frame")
        offset = PACKET_BASE - DTCM_BASE
        dtcm[offset:offset + len(packet)] = packet
    return itcm, dtcm


def load_elf_text(path: Path) -> tuple[int, bytes]:
    """Keep the flat bus-addressed format used by the legacy simulation tools."""
    _, segments = read_elf(path)
    start = segments[0].address
    end = segments[-1].address + segments[-1].size
    if end - start > MAX_FLAT_BYTES:
        raise ValueError("ELF span is too large for a flat image")
    image = bytearray(end - start)
    for segment in segments:
        offset = segment.address - start
        image[offset:offset + len(segment.contents)] = segment.contents
    return start, bytes(image)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("-o", "--output", type=Path, help="flat image with byte-addressed @ directive")
    parser.add_argument("--base", type=lambda value: int(value, 0))
    parser.add_argument("--itcm", type=Path, help="ITCM readmemh image with word indices starting at zero")
    parser.add_argument("--dtcm", type=Path, help="DTCM readmemh image with word indices starting at zero")
    parser.add_argument("--packet", type=Path, help="overlay a runtime fixture in DTCM")
    args = parser.parse_args()
    try:
        if args.itcm or args.dtcm:
            if not (args.itcm and args.dtcm) or args.output or args.base is not None:
                parser.error("use both --itcm and --dtcm without --output or --base")
            inputs = {args.input.resolve()}
            if args.packet:
                inputs.add(args.packet.resolve())
            outputs = {args.itcm.resolve(), args.dtcm.resolve()}
            if len(outputs) != 2 or inputs & outputs:
                parser.error("TCM output paths must be distinct from each other and the inputs")
            packet = args.packet.read_bytes() if args.packet else None
            itcm, dtcm = tcm_images(args.input, packet)
            write_hex(args.itcm, itcm, 0)
            write_hex(args.dtcm, dtcm, 0)
        elif args.output and not args.packet:
            if args.input.suffix == ".bin":
                base, image = RESET_PC, args.input.read_bytes()
            else:
                base, image = load_elf_text(args.input)
            if args.base is not None:
                base = args.base
            if not 0 <= base < 1 << 32 or base + len(image) > 1 << 32 or base % 4:
                raise ValueError("flat image requires a word-aligned 32-bit address range")
            write_hex(args.output, image, base)
        else:
            parser.error("choose --output or both --itcm and --dtcm")
    except (OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
