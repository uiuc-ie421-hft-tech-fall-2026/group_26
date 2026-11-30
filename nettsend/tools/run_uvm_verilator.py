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
    if run_case(folder / "seed_1", image, seed=1):
        return 1

    # Exercise the legacy packet ISA without installing any UVM sequence.
    packet_dir = OUT / "packet_bootstrap"
    packet_dir.mkdir(parents=True, exist_ok=True)
    packet_image = packet_dir / "frame.bin"
    packet_image.write_bytes(bytes((0x11, 0x22, 0x33, 0x44, 0x55)))

    def pkt(funct3, rd=0, immediate=0):
        return (immediate << 20) | (funct3 << 12) | (rd << 7) | 0x0B

    words = [pkt(3, 1), pkt(4, 2), pkt(0, 3), pkt(1, 4, 1),
             pkt(2, 5), pkt(5), pkt(3, 6), pkt(4, 7), 0x0000006F]
    program = packet_dir / "program.hex"
    program.write_text("@aaaaa000\n" + "".join(f"{word:08x}\n" for word in words))
    return run_case(packet_dir / "seed_3", program, seed=3, packet=packet_image)


def run_case(run_dir, image, seed, packet=None):
    run_dir.mkdir(exist_ok=True)
    command = [str(BINARY), f"+PROG={image}", f"+SEED={seed}", "+RESET_MODE=none"]
    if packet is not None:
        command.append(f"+PKT={packet}")
    result = subprocess.run(command, cwd=run_dir, text=True, capture_output=True, timeout=120)
    log = result.stdout + result.stderr
    log_path = run_dir / "simulation.log"
    log_path.write_text(log)
    if result.returncode or not re.search(r"UVM_ERROR\s*:\s*0\b", log) or not re.search(r"UVM_FATAL\s*:\s*0\b", log):
        print(f"UVM simulation failed; see {log_path}", file=sys.stderr)
        return 1
    compare_command = [sys.executable, str(ROOT / "tools/compare_uvm_iss.py"), "--mem", str(image)]
    if packet is not None:
        compare_command.extend(("--pkt", str(packet)))
    compare = subprocess.run(compare_command, cwd=run_dir, check=False)
    return compare.returncode


if __name__ == "__main__":
    sys.exit(main())
