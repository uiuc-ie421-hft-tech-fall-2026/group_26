#!/usr/bin/env python3
"""Run the RV32I, packet ISA, and mixed UVM sequences with Verilator."""

import argparse
import csv
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
BINARY = ROOT / "sim/obj_uvm_verilator/Vns_cpu_tb"
CASES = {
    "rv32": "ns_rv32_sequence_test",
    "packet": "ns_packet_sequence_test",
    "mixed": "ns_mixed_sequence_test",
}
RV_OPCODES = {0x37, 0x17, 0x6F, 0x67, 0x63, 0x03, 0x23, 0x13, 0x33, 0x0F, 0x73}


def check_retirement(case, path):
    with path.open(newline="") as stream:
        rows = list(csv.DictReader(stream))
    if not rows:
        raise RuntimeError(f"{case}: no instructions retired")
    opcodes = [int(row["inst"], 16) & 0x7F for row in rows]
    if case == "rv32":
        if not RV_OPCODES <= set(opcodes):
            raise RuntimeError(f"RV32 sequence missed opcodes {sorted(RV_OPCODES - set(opcodes))}")
        instructions = [int(row["inst"], 16) for row in rows]
        funct3 = lambda inst: (inst >> 12) & 7
        if {funct3(inst) for inst in instructions if (inst & 0x7F) == 0x13} != set(range(8)):
            raise RuntimeError("RV32 sequence missed an immediate ALU function")
        reg_variants = {(funct3(inst), (inst >> 25) & 0x7F) for inst in instructions
                        if (inst & 0x7F) == 0x33}
        if not ({(kind, 0) for kind in range(8)} | {(0, 0x20), (5, 0x20)}) <= reg_variants:
            raise RuntimeError("RV32 sequence missed a register ALU variant")
        for opcode, expected in ((0x03, {0, 1, 2, 4, 5}), (0x23, {0, 1, 2})):
            actual = {funct3(inst) for inst in instructions if (inst & 0x7F) == opcode}
            if not expected <= actual:
                raise RuntimeError(f"RV32 sequence missed memory widths {sorted(expected - actual)}")
        branches = {(funct3(int(row["inst"], 16)),
                     int(row["next_pc"], 16) != int(row["pc"], 16) + 4)
                    for row in rows if (int(row["inst"], 16) & 0x7F) == 0x63}
        if not {(kind, taken) for kind in (0, 1, 4, 5, 6, 7)
                for taken in (False, True)} <= branches:
            raise RuntimeError("RV32 sequence missed a branch kind or direction")
    if case == "packet":
        kinds = {((int(row["inst"], 16) >> 12) & 7) for row in rows if
                 (int(row["inst"], 16) & 0x7F) == 0x0B}
        if kinds != set(range(6)):
            raise RuntimeError(f"packet sequence missed operation kinds {sorted(set(range(6)) - kinds)}")
    if case == "mixed":
        types = ["packet" if opcode == 0x0B else "rv32" for opcode in opcodes[:-1]]
        switches = sum(a != b for a, b in zip(types, types[1:]))
        if switches < 8:
            raise RuntimeError(f"mixed sequence retired only {switches} ISA transitions")


def run_case(case, test_name, seed, out):
    run_dir = out / case / f"seed_{seed}"
    run_dir.mkdir(parents=True, exist_ok=True)
    command = [str(BINARY), f"+UVM_TESTNAME={test_name}", f"+SEED={seed}",
               "+verilator+coverage+file+coverage.dat"]
    result = subprocess.run(command, cwd=run_dir, text=True, capture_output=True, timeout=120)
    log = result.stdout + result.stderr
    (run_dir / "simulation.log").write_text(log)
    if result.returncode or not re.search(r"UVM_ERROR\s*:\s*0\b", log) or \
            not re.search(r"UVM_FATAL\s*:\s*0\b", log):
        raise RuntimeError(f"{case} seed {seed}: UVM failed; see {run_dir / 'simulation.log'}")
    program = run_dir / "sequence_program.hex"
    trace = run_dir / "uvm_trace.csv"
    coverage = run_dir / "coverage.dat"
    if not program.is_file() or not trace.is_file() or not coverage.is_file():
        raise RuntimeError(f"{case} seed {seed}: missing sequence, trace, or coverage output")
    check_retirement(case, trace)
    compare = [sys.executable, str(ROOT / "tools/compare_uvm_iss.py"), "--mem", str(program)]
    if case != "rv32":
        for index in range(2):
            frame = run_dir / f"sequence_packet_{index}.bin"
            if not frame.is_file():
                raise RuntimeError(f"{case} seed {seed}: missing {frame.name}")
            compare += ["--pkt", str(frame)]
    subprocess.run(compare, cwd=run_dir, check=True)
    print(f"PASS sequence {case} seed={seed}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "sim/obj_uvm_sequences")
    parser.add_argument("--seeds", nargs="+", type=int, default=[1, 7, 23])
    args = parser.parse_args()
    try:
        subprocess.run(["make", "build-uvm-verilator"], cwd=ROOT, check=True)
        for case, test_name in CASES.items():
            for seed in args.seeds:
                run_case(case, test_name, seed, args.out.resolve())
    except (OSError, RuntimeError, subprocess.SubprocessError) as exc:
        print(f"UVM sequence run failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
