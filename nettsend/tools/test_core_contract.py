#!/usr/bin/env python3
"""Compare faulting/valid runtime programs, final state, and timing with the ISS."""

from __future__ import annotations

import csv
import json
from pathlib import Path
import random
import subprocess

from asm2hex import assemble, enc_i, enc_r
from rv32i_iss import CoreFault, ISS, Mem, PacketWindow, RESET_PC, write_trace

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "sim/obj_core_contract/cases"
SEEDS = (1, 2, 7, 23)


def random_program(seed: int) -> str:
    rng = random.Random(seed)
    lines = ["li x31, 4096", "li x1, 0x80000000", "li x2, 0xffffffff"]
    for n in range(100):
        rd, a, b = (rng.randrange(1, 25) for _ in range(3))
        kind = rng.randrange(5)
        if n % 17 == 0:
            lines += [f"beq x{a}, x{a}, skip{n}", ".word 0xffffffff", f"skip{n}:"]
        elif kind == 0:
            op = rng.choice(["add", "sub", "xor", "and", "or", "sll", "srl", "sra", "slt", "sltu"])
            lines.append(f"{op} x{rd}, x{a}, x{b}")
        elif kind == 1:
            op = rng.choice(["addi", "xori", "ori", "andi", "slti", "sltiu"])
            lines.append(f"{op} x{rd}, x{a}, {rng.randrange(-2048,2048)}")
        elif kind == 2:
            op = rng.choice(["slli", "srli", "srai"])
            lines.append(f"{op} x{rd}, x{a}, {rng.randrange(32)}")
        elif kind == 3:
            op = rng.choice(["sw", "sh", "sb"])
            width = {"sw":4, "sh":2, "sb":1}[op]
            lines.append(f"{op} x{a}, {width*rng.randrange(64//width)}(x31)")
        else:
            op = rng.choice(["lw", "lh", "lhu", "lb", "lbu"])
            width = {"lw":4, "lh":2, "lhu":2, "lb":1, "lbu":1}[op]
            lines.append(f"{op} x{rd}, {width*rng.randrange(64//width)}(x31)")
    lines += ["rdcycle x25", "rdinstret x26", "j ."]
    return "\n".join(lines)


def cases():
    prefix = "li a0, 123\nsw a0, 0(x0)\n"
    suffix = "\npkt.pop\nsw x0, 0(x0)\nli a0, 99\nj .\n"
    invalid = {
        "unknown_opcode": 0xffffffff,
        "zero_encoding": 0,
        "multiply_without_m": enc_r(1, 0, 0, 0, 10, 0x33),
        "bad_register_funct7": enc_r(0x20, 0, 0, 7, 10, 0x33),
        "bad_shift_immediate": enc_i(0x020, 0, 1, 10, 0x13),
        "bad_right_shift": enc_i(0x060, 0, 5, 10, 0x13),
        "bad_jalr_funct3": enc_i(0, 0, 1, 10, 0x67),
        "bad_branch_funct3": 0x00002063,
        "bad_load_width": enc_i(0, 0, 3, 10, 0x03),
        "bad_store_width": 0x00003023,
        "unimplemented_send": enc_i(0, 0, 6, 10, 0x0b),
        "reserved_packet": enc_i(0, 0, 7, 10, 0x0b),
        "pop_with_rd": enc_i(0, 0, 5, 10, 0x0b),
        "valid_with_rs1": enc_i(0, 1, 3, 10, 0x0b),
        "len_with_imm": enc_i(1, 0, 4, 10, 0x0b),
        "ecall": 0x00000073,
        "ebreak": 0x00100073,
        "fence_i": 0x0000100f,
        "unknown_csr": enc_i(0x123, 0, 2, 10, 0x73),
        "time_not_implemented": enc_i(0xc01, 0, 2, 10, 0x73),
        "csrrw_readonly_zero": enc_i(0xc00, 0, 1, 10, 0x73),
        "csrrwi_readonly_zero": enc_i(0xc00, 0, 5, 10, 0x73),
        "csrrs_nonzero_register_even_if_zero": enc_i(0xc00, 1, 2, 10, 0x73),
        "csrrci_nonzero_immediate": enc_i(0xc00, 1, 7, 10, 0x73),
    }
    for name, inst in invalid.items():
        yield name, prefix + f".word {inst:#x}" + suffix, {}
    for op, offsets in (("lw", (1,2,3)), ("lh", (1,3)), ("lhu", (1,3)), ("sw", (1,2,3)), ("sh", (1,3))):
        for offset in offsets:
            yield f"misaligned_{op}_{offset}", prefix + f"{op} a0, {offset}(x0)" + suffix, {}
    yield "misaligned_taken_jal", prefix + ".word 0x002000ef" + suffix, {}
    yield "misaligned_taken_branch", prefix + "beq a0, a0, 2" + suffix, {}
    yield "misaligned_jalr", prefix + "li t0, 0xaaaaa002\njalr ra, t0, 0" + suffix, {}
    yield "untaken_misaligned_branch", "li a0, 1\nbeq a0, x0, 2\nrdinstret a1\nj .", {}
    yield "data_read_fault", prefix + "lw a1, 256(x0)" + suffix, {"bad_data":0x100}
    yield "data_write_fault", prefix + "sw a0, 256(x0)" + suffix, {"bad_data":0x100}
    yield "older_bus_error_beats_younger_illegal", prefix + "lw a1, 256(x0)\n.word 0xffffffff" + suffix, {"bad_data":0x100}
    yield "fetch_fault", prefix + "addi a1, x0, 5" + suffix, {"bad_fetch":RESET_PC+8}
    yield "discard_wrong_path_fetch_fault", "jal x0, target\n.word 0xffffffff\ntarget:\nli a0, 7\nj .", {"bad_fetch":RESET_PC+4}
    yield "all_readonly_csr_forms", "\n".join(
        [f".word {enc_i(csr,0,op,rd,0x73):#x}" for csr in (0xc00,0xc80,0xc02,0xc82) for op,rd in ((2,10),(3,11),(6,12),(7,0))] + ["j ."]), {}
    yield "counter_dependencies", (ROOT / "tests/asm/counters.s").read_text(), {}
    yield "error_flags_without_response", (ROOT / "tests/asm/counters.s").read_text(), {"error_noise":True}
    yield "signed_li_label_and_x0", "li a0, 0xffffffff\naddi x0, a0, 3\nbeq a0, a0, good\n.word 0xffffffff\ngood:\nli a1, 5\nj .", {}
    for name, mode, program in (
        ("reset_fetch", "fetch", "li a0, 7\nrdinstret a1\nj ."),
        ("reset_memory", "memory", "lw a0, 0(x0)\nrdinstret a1\nj ."),
        ("reset_csr", "csr", "rdcycle a0\nrdinstret a1\nj ."),
        ("reset_pop", "pop", "pkt.pop\nrdinstret a1\nj ."),
        ("reset_fault", "fault", ".word 0xffffffff"),
    ):
        yield name, program, {"reset": mode}
    for program_seed in (11, 29, 71):
        yield f"generated_dependency_{program_seed}", random_program(program_seed), {}
    yield "counter_rollover", "\n".join(["rdcycleh a0", "rdcycle a1", "rdinstreth a2", "rdinstret a3", "rdinstreth a4", "rdcycleh a5", "j ."]), {"rollover": True}


def run_case(name, program, options, seed):
    directory = OUT / f"{name}_{seed}"
    directory.mkdir(parents=True, exist_ok=True)
    blob = assemble(program)
    image, trace, csr, state = (directory / name for name in ("program.hex", "dut.csv", "csr.csv", "state.json"))
    image.write_text(f"@{RESET_PC:08x}\n" + "".join(f"{int.from_bytes(blob[n:n+4], 'little'):08x}\n" for n in range(0,len(blob),4)))
    rollover = options.get("rollover", False)
    binary = ROOT / ("sim/obj_core_rollover/Vtb_core_contract" if rollover else "sim/obj_core_contract/Vtb_core_contract")
    command = [str(binary), f"+PROG={image}", f"+TRACE={trace}", f"+CSR_EVENTS={csr}", f"+STATE={state}", f"+SEED={seed}"]
    for key, arg in (("bad_data","BAD_DATA"),("bad_fetch","BAD_FETCH")):
        if key in options: command.append(f"+{arg}={options[key]:08x}")
    if "reset" in options: command.append(f"+RESET_MODE={options['reset']}")
    if options.get("error_noise"): command.append("+ERROR_NOISE=1")
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=30)
    (directory / "run.log").write_text(result.stdout + result.stderr)
    if result.returncode: raise AssertionError(f"{name} seed={seed}: {result.stdout[-2000:]} {result.stderr[-1000:]}")
    samples = {}
    with csr.open() as stream:
        for row in csv.DictReader(stream):
            order = int(row["order"])
            if order in samples: raise AssertionError("duplicated CSR sample")
            samples[order] = (int(row["cycle"],16),int(row["instret"],16))
    memory = Mem()
    memory.bytes.update({RESET_PC+i:byte for i,byte in enumerate(blob)})
    initial_instret = 0xfffffffc if rollover else 0
    iss = ISS(memory, PacketWindow([(ROOT / "tests/fixtures/add_order.bin").read_bytes()]), csr_events=samples,
              initial_instret=initial_instret, imem_faults=[options["bad_fetch"]] if "bad_fetch" in options else [],
              dmem_faults=[options["bad_data"]] if "bad_data" in options else [])
    rows, expected_fault = [], None
    for _ in range(2000):
        try:
            rows.append(iss.step())
        except CoreFault as fault:
            expected_fault = fault
            break
        if iss.halted: break
    else: raise AssertionError("reference did not terminate")
    reference = directory / "iss.csv"
    write_trace(reference, rows)
    if reference.read_text() != trace.read_text():
        raise AssertionError(f"{name} seed={seed}: trace mismatch; inspect {directory}")
    actual = json.loads(state.read_text())
    if "bad_fetch" in options and actual["fetch_errors_seen"] == 0:
        raise AssertionError(f"{name}: intended fetch-error injection never reached the interface")
    expected = (expected_fault.code, expected_fault.pc, expected_fault.inst, expected_fault.value) if expected_fault else (0,0,0,0)
    if tuple(actual[k] for k in ("code","pc","inst","value")) != expected:
        raise AssertionError(f"{name}: fault metadata {actual} expected {expected}")
    if actual["commits"] != len(rows) or actual["regs"] != iss.x:
        raise AssertionError(f"{name}: retirement/register state mismatch")
    if actual["memory"] != [iss.mem.read32(0x1000+4*n) for n in range(64)]:
        raise AssertionError(f"{name}: memory state mismatch")
    if actual["pops"] != sum(row["pkt_pop"] for row in rows):
        raise AssertionError(f"{name}: actual packet pulse count disagrees with retired/reference effects")
    return {"name":name,"seed":seed,"instructions":len(rows),"fault":expected[0],"csr_samples":len(samples),"result":"PASS"}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    results = []
    for name, program, options in cases():
        for seed in SEEDS:
            result = run_case(name, program, options, seed)
            results.append(result)
            print(f"PASS core-contract {name} seed={seed} retired={result['instructions']} fault={result['fault']}", flush=True)
    (OUT.parent / "results.json").write_text(json.dumps(results,indent=2)+"\n")
    print(f"PASS core contract: {len(results)} runtime program/seed comparisons with independent counters and actual-effect checks")


if __name__ == "__main__":
    main()
