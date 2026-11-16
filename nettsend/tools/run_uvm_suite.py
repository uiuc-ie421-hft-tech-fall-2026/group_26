#!/usr/bin/env python3
"""Generate directed/random UVM programs and optionally run them with Questa."""
import argparse
import os
from pathlib import Path
import subprocess
import sys

from asm2hex import assemble
from rv32i_iss import RESET_PC
from test_core_contract import random_program

ROOT = Path(__file__).resolve().parents[1]


def cases():
    yield "dependencies", (ROOT / "tests/asm/load_use.s").read_text(), {}
    yield "branch_stalls", (ROOT / "tests/asm/branch_stall.s").read_text(), {}
    yield "store_load", (ROOT / "tests/asm/store_load.s").read_text(), {}
    yield "illegal", "addi x1,x0,7\n.word 0xffffffff\naddi x2,x0,8\nj .", {}
    yield "unsupported_csr", "addi x1,x0,7\n.word 0xc00010f3\nj .", {}
    yield "misaligned", "addi x1,x0,7\nsw x1,0(x0)\nlw x2,1(x0)\nj .", {}
    yield "data_error", "addi x1,x0,7\nsw x1,256(x0)\nj .", {"dmem_fault": 0x100}
    yield "fetch_error", "addi x1,x0,7\naddi x2,x0,8\nj .", {"imem_fault": RESET_PC + 4}
    yield "reset_fetch", "addi x1,x0,7\nrdinstret x2\nj .", {"reset": "fetch"}
    yield "reset_memory", "lw x1,0(x0)\naddi x2,x1,7\nrdinstret x3\nj .", {"reset": "memory"}
    yield "counter_rollover", "rdcycleh x1\nrdcycle x2\nrdinstreth x3\nrdinstret x4\nrdinstreth x5\nj .", {"rollover": True}
    for seed in (11, 29, 71):
        yield f"random_{seed}", random_program(seed), {}


def generate(out):
    output = []
    for name, source, options in cases():
        folder = out / name
        folder.mkdir(parents=True, exist_ok=True)
        blob = assemble(source)
        image = folder / "program.hex"
        image.write_text(f"@{RESET_PC:08x}\n" + "".join(
            f"{int.from_bytes(blob[n:n + 4], 'little'):08x}\n" for n in range(0, len(blob), 4)))
        output.append((name, folder, image, options))
    return output


def run_command(command, **kwargs):
    print("+", " ".join(map(str, command)), flush=True)
    return subprocess.run(list(map(str, command)), check=True, **kwargs)


def run_suite(out, generated, seeds):
    uvm_home = os.environ.get("UVM_HOME")
    if not uvm_home or not (Path(uvm_home) / "src/uvm_macros.svh").is_file():
        raise ValueError("set UVM_HOME to the Questa UVM installation containing src/uvm_macros.svh")
    work = out / "work"
    if not work.exists():
        run_command(["vlib", work], cwd=ROOT)
    sources = ["rtl/pkg/nettsend_v1_pkg.sv", "rtl/pkg/types.sv", "rtl/regfile.sv",
               "rtl/cpu_pipeline.sv", "sim/core_checker.sv", "uvm/ns_cpu_if.sv",
               "uvm/ns_cpu_uvm_pkg.sv", "uvm/ns_cpu_tb.sv"]
    run_command(["vlog", "-sv", "-cover", "bcesft", "-work", work, "-L", "uvm",
                 f"+incdir+{uvm_home}/src", "+incdir+uvm", *sources], cwd=ROOT)
    for name, folder, image, options in generated:
        for seed in seeds:
            case_dir = folder / f"seed_{seed}"
            case_dir.mkdir(exist_ok=True)
            command = ["vsim", "-c", "-coverage", "-onfinish", "stop", "-lib", work, "-L", "uvm"]
            if options.get("rollover"):
                command += ["-gCYCLE_RESET_VALUE=64'h00000000fffffff0", "-gINSTRET_RESET_VALUE=64'h00000000fffffffc"]
            command += ["ns_cpu_tb", f"+PROG={image}", f"+SEED={seed}",
                        f"+RESET_MODE={options.get('reset', 'none')}"]
            for key, plusarg in (("imem_fault", "IMEM_FAULT"), ("dmem_fault", "DMEM_FAULT")):
                if key in options:
                    command.append(f"+{plusarg}={options[key]:08x}")
            command += ["-do", "run -all; coverage save coverage.ucdb; quit -f"]
            result = subprocess.run(command, cwd=case_dir, text=True, capture_output=True, timeout=120)
            (case_dir / "simulation.log").write_text(result.stdout + result.stderr)
            if result.returncode or "UVM_ERROR :    0" not in result.stdout or "UVM_FATAL :    0" not in result.stdout:
                raise RuntimeError(f"{name} seed {seed}: simulation failed; see {case_dir / 'simulation.log'}")
            compare = [sys.executable, ROOT / "tools/compare_uvm_iss.py", "--mem", image]
            for key in ("imem_fault", "dmem_fault"):
                if key in options:
                    compare += ["--" + key.replace("_", "-"), hex(options[key])]
            if options.get("rollover"):
                compare += ["--initial-instret", "0xfffffffc"]
            run_command(compare, cwd=case_dir)
            print(f"PASS {name} seed={seed}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "sim/obj_uvm")
    parser.add_argument("--run", action="store_true", help="compile and run with Questa")
    parser.add_argument("--seeds", nargs="+", type=int, default=[1, 7, 23])
    args = parser.parse_args()
    try:
        out = args.out.resolve()
        out.mkdir(parents=True, exist_ok=True)
        generated = generate(out)
        print(f"Generated {len(generated)} programs under {out}", flush=True)
        if args.run:
            run_suite(out, generated, args.seeds)
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        print(f"UVM suite failed: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
