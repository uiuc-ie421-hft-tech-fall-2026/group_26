#!/usr/bin/env python3
"""Run randomized packet ownership UVM transactions with Verilator."""

import argparse
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim", type=Path, default=ROOT / "sim/obj_uvm_ownership/Vns_ownership_tb")
    parser.add_argument("--seeds", nargs="+", type=int, default=[1, 7, 23])
    parser.add_argument("--out", type=Path, default=ROOT / "sim/obj_uvm_ownership/runs")
    args = parser.parse_args()
    binary = args.sim.resolve()
    out = args.out.resolve()
    if not binary.is_file():
        print(f"missing simulator binary: {binary}; build with make build-uvm-ownership-verilator", file=sys.stderr)
        return 2
    for seed in args.seeds:
        run_dir = out / f"seed_{seed}"
        run_dir.mkdir(parents=True, exist_ok=True)
        result = subprocess.run(
            [str(binary), f"+SEED={seed}", "+verilator+coverage+file+coverage.dat"],
            cwd=run_dir, text=True, capture_output=True, timeout=180,
        )
        log = result.stdout + result.stderr
        (run_dir / "simulation.log").write_text(log)
        if result.returncode or not re.search(r"UVM_ERROR\s*:\s*0\b", log) or \
                not re.search(r"UVM_FATAL\s*:\s*0\b", log):
            print(f"seed {seed} failed; see {run_dir / 'simulation.log'}", file=sys.stderr)
            return 1
        if not (run_dir / "coverage.dat").is_file():
            print(f"seed {seed} did not produce coverage.dat", file=sys.stderr)
            return 1
        print(f"PASS ownership UVM seed={seed}", flush=True)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, subprocess.SubprocessError) as exc:
        print(f"ownership UVM failed: {exc}", file=sys.stderr)
        sys.exit(1)
