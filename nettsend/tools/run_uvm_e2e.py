#!/usr/bin/env python3
"""Run the full RX-to-CPU-to-TX UVM smoke flow with Verilator."""

import argparse
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim", type=Path, default=ROOT / "sim/obj_uvm_e2e/Vns_e2e_tb")
    parser.add_argument("--images", type=Path, default=ROOT / "sim/obj_uvm_e2e")
    parser.add_argument("--seeds", nargs="+", type=int, default=[1, 7, 23])
    args = parser.parse_args()
    binary, images = args.sim.resolve(), args.images.resolve()
    if not binary.is_file() or not (images / "exit_pc.txt").is_file():
        print("missing simulator or firmware images; build with make build-uvm-e2e-verilator", file=sys.stderr)
        return 2
    exit_pc = int((images / "exit_pc.txt").read_text().strip(), 16)
    for seed in args.seeds:
        run_dir = ROOT / "sim/obj_uvm_e2e" / f"seed_{seed}"
        run_dir.mkdir(parents=True, exist_ok=True)
        result = subprocess.run([
            str(binary), f"+ITCM={images / 'itcm.hex'}",
            f"+DTCM={images / 'dtcm.hex'}", f"+EXIT_PC={exit_pc:08x}",
            f"+SEED={seed}", "+CSR_EVENTS=csr.csv", "+verilator+coverage+file+coverage.dat",
        ], cwd=run_dir, text=True, capture_output=True, timeout=120)
        log = result.stdout + result.stderr
        (run_dir / "simulation.log").write_text(log)
        if result.returncode or not re.search(r"UVM_ERROR\s*:\s*0\b", log) or \
                not re.search(r"UVM_FATAL\s*:\s*0\b", log):
            print(f"seed {seed} failed; see {run_dir / 'simulation.log'}", file=sys.stderr)
            return 1
        if not (run_dir / "coverage.dat").is_file():
            print(f"seed {seed} did not produce coverage.dat", file=sys.stderr)
            return 1
        print(f"PASS full RX-to-CPU-to-TX UVM seed={seed}", flush=True)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, subprocess.SubprocessError, RuntimeError) as exc:
        print(f"end-to-end UVM failed: {exc}", file=sys.stderr)
        sys.exit(1)
