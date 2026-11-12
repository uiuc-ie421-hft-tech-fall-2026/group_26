#!/usr/bin/env python3
"""Fail if an ELF uses unsupported opcodes or lacks required symbols."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

BAD = re.compile(
    r"^\s*[0-9a-f]+:\s+[0-9a-f]+\s+(mul|mulh|mulhu|mulhsu|div|divu|rem|remu|c\.|ecall|ebreak|mret|csrrw)\b"
)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("elf")
    ap.add_argument("--objdump", default="llvm-objdump")
    ap.add_argument("--nm", default="llvm-nm")
    ap.add_argument("--require-rx", action="store_true")
    args = ap.parse_args()
    elf = Path(args.elf)
    dis = subprocess.check_output([args.objdump, "-d", str(elf)], text=True)
    for line in dis.splitlines():
        if BAD.search(line):
            print(f"unsupported opcode in {elf}: {line.strip()}", file=sys.stderr)
            return 1
    if args.require_rx:
        nm = subprocess.check_output([args.nm, str(elf)], text=True)
        if "_rx_frames_start" not in nm:
            print(f"missing _rx_frames_start in {elf}", file=sys.stderr)
            return 1
        if "all_frame_bytes" in nm:
            print(f"compiled-in all_frame_bytes still present in {elf}", file=sys.stderr)
            return 1
    print(f"disasm ok {elf}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
