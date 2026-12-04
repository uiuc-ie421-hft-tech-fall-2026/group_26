#!/usr/bin/env python3
"""Build tiny custom-instruction firmware and TCM images for e2e UVM."""

import argparse
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools"))
from asm2hex import RESET_PC, assemble  # noqa: E402
from elf2hex import DTCM_BYTES, ITCM_BYTES, write_hex  # noqa: E402


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--outdir", type=Path, default=ROOT / "sim/obj_uvm_e2e")
    parser.add_argument("--source", type=Path, default=ROOT / "uvm/ns_e2e_smoke.s")
    args = parser.parse_args()
    outdir = args.outdir.resolve()
    outdir.mkdir(parents=True, exist_ok=True)
    source = args.source.read_text()
    image = assemble(source)
    if len(image) > ITCM_BYTES:
        raise ValueError("e2e firmware exceeds ITCM")
    lines = [line.split("#", 1)[0].strip() for line in source.splitlines()]
    done_index = next(i for i, line in enumerate(lines) if line == "done:")
    # The image uses only one-word instructions and small immediates before done.
    done_words = sum(bool(line) and not line.endswith(":") for line in lines[:done_index])
    if len(image) % 4 or done_words * 4 >= len(image):
        raise ValueError("could not determine firmware completion loop")
    write_hex(outdir / "itcm.hex", image, 0)
    write_hex(outdir / "dtcm.hex", bytes(DTCM_BYTES), 0)
    (outdir / "exit_pc.txt").write_text(f"{RESET_PC + done_words * 4:08x}\n")
    print(f"built e2e TCM images ({len(image)} firmware bytes), exit={RESET_PC + done_words * 4:08x}")


if __name__ == "__main__":
    main()
