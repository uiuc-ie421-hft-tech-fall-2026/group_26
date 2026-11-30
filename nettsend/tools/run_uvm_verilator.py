#!/usr/bin/env python3
"""Run one pipeline UVM test with the local Verilator binary and compare with the ISS."""

from pathlib import Path
import re
import subprocess
import sys

from run_uvm_suite import generate

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "sim/obj_uvm_cases"
BINARY = ROOT / "sim/obj_uvm_verilator/Vns_cpu_tb"


def main():
    generated = generate(OUT)
    _, folder, image, _ = next(case for case in generated if case[0] == "dependencies")
    run_dir = folder / "seed_1"
    run_dir.mkdir(exist_ok=True)
    command = [str(BINARY), f"+PROG={image}", "+SEED=1", "+RESET_MODE=none"]
    result = subprocess.run(command, cwd=run_dir, text=True, capture_output=True, timeout=120)
    log = result.stdout + result.stderr
    log_path = run_dir / "simulation.log"
    log_path.write_text(log)
    if result.returncode or not re.search(r"UVM_ERROR\s*:\s*0\b", log) or not re.search(r"UVM_FATAL\s*:\s*0\b", log):
        print(f"UVM simulation failed; see {log_path}", file=sys.stderr)
        return 1
    compare = subprocess.run(
        [sys.executable, str(ROOT / "tools/compare_uvm_iss.py"), "--mem", str(image)],
        cwd=run_dir,
        check=False,
    )
    return compare.returncode


if __name__ == "__main__":
    sys.exit(main())
