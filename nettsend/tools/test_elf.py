#!/usr/bin/env python3
"""Boot a single ordinary-load ELF with varied runtime frames and check RTL state."""

import argparse
import csv
from pathlib import Path
import struct
import subprocess
import sys

from elf2hex import (
    DTCM_BASE, DTCM_BYTES, ITCM_BYTES, PACKET_BASE, RESET_PC, ROOT, STACK_BOTTOM,
    read_elf, write_hex,
)
from rv32i_iss import ISS, Mem, compare_traces, validate_encoding, write_trace

OUT = ROOT / "sim/obj_elf"
OUTPUT_SYMBOLS = {
    "side": "parsed_side",
    "price": "parsed_price",
    "quantity": "parsed_qty",
    "best_bid": "best_bid_price",
    "best_ask": "best_ask_price",
    "status": "workload_status",
}


def run(command, log):
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=30)
    log.write_text(result.stdout + result.stderr)
    return result


def ram_bytes(path, size):
    image = bytearray()
    for line in path.read_text().splitlines():
        word = line.split("//", 1)[0].strip()
        if word == "@00000000" or not word:
            continue
        image.extend(struct.pack("<I", int(word, 16)))
    if len(image) != size:
        raise AssertionError(f"{path} contains {len(image)} bytes, expected {size}")
    return image


def fixtures():
    frame = (ROOT / "tests/fixtures/add_order.bin").read_bytes()
    yield "checked_in_bid", frame
    for name, msg_type, side, price, qty in (
        ("runtime_ask", ord("A"), 1, 0x10203040, 733),
        ("wide_bid", ord("A"), 0, 0x80000001, 0xFEDCBA98),
        ("max_ask", ord("A"), 1, 0xFFFFFFFF, 0xFFFFFFFF),
        ("bad_side", ord("A"), 2, 50, 3),
        ("bad_type", ord("D"), 0, 50, 3),
        ("zero_price", ord("A"), 1, 0, 3),
        ("zero_quantity", ord("A"), 0, 50, 0),
    ):
        yield name, frame[:42] + struct.pack(">BBII", msg_type, side, price, qty)


def oracle(frame):
    msg_type, side, price, quantity = struct.unpack_from(">BBII", frame, 42)
    status = int(msg_type != ord("A") or side > 1 or price == 0 or quantity == 0)
    return {
        "side": side,
        "price": price,
        "quantity": quantity,
        "best_bid": price if status == 0 and side == 0 else 0,
        "best_ask": price if status == 0 and side == 1 else 0,
        "status": status,
    }


def reference(itcm, dtcm, csr_path, exit_pc, status, trace_path):
    memory = Mem()
    memory.bytes.update({RESET_PC + i: b for i, b in enumerate(itcm)})
    memory.bytes.update({DTCM_BASE + i: b for i, b in enumerate(dtcm)})
    with csr_path.open() as stream:
        samples = {
            int(row["order"]): (int(row["cycle"], 16), int(row["instret"], 16))
            for row in csv.DictReader(stream)
        }
    iss = ISS(memory, csr_events=samples)
    rows = []
    for _ in range(20000):
        row = iss.step()
        rows.append(row)
        if iss.halted:
            if row["pc"] != exit_pc or iss.x[10] != status:
                raise AssertionError("ISS reached the wrong exit marker or status")
            break
    else:
        raise AssertionError("ISS timed out")
    write_trace(trace_path, rows)
    return memory, rows, samples


def verify_case(name, frame, elf, symbols):
    directory = OUT / name
    directory.mkdir(parents=True, exist_ok=True)
    packet_path = directory / "frame.bin"
    packet_path.write_bytes(frame)
    itcm, dtcm, csr_path, trace_path, dump_path = (
        directory / leaf for leaf in ("itcm.hex", "dtcm.hex", "csr.csv", "dut.csv", "final.hex")
    )
    subprocess.run(
        [sys.executable, str(ROOT / "tools/elf2hex.py"), str(elf), "--itcm", str(itcm),
         "--dtcm", str(dtcm), "--packet", str(packet_path)], check=True,
    )

    expected = oracle(frame)
    host = run([str(OUT / "tick_sanitized"), str(packet_path)], directory / "host.log")
    if host.returncode != expected["status"] or host.stderr:
        raise AssertionError(f"{name}: host exit {host.returncode}, stderr {host.stderr}")
    if expected["status"] == 0:
        fields = dict(line.split() for line in host.stdout.splitlines())
        for field in OUTPUT_SYMBOLS.keys() - {"status"}:
            if int(fields[field]) != expected[field]:
                raise AssertionError(f"{name}: host {field} disagrees with packet oracle")

    initial_data = ram_bytes(dtcm, DTCM_BYTES)
    if name == "runtime_ask":
        # Verify startup independently of the loader's zero-filled BSS.
        offset = symbols["_sbss"] - DTCM_BASE
        size = symbols["_ebss"] - symbols["_sbss"]
        initial_data[offset:offset + size] = bytes([0xA5]) * size
        write_hex(dtcm, initial_data, 0)
    command = [
        str(OUT / "Vtb_elf"), f"+ITCM={itcm}", f"+DTCM={dtcm}", f"+TRACE={trace_path}",
        f"+DUMP={dump_path}", f"+CSR_EVENTS={csr_path}", f"+EXIT_PC={symbols['_exit']:08x}",
        f"+EXIT_STATUS={expected['status']}",
    ]
    sim = run(command, directory / "sim.log")
    if sim.returncode:
        raise AssertionError(f"{name}: {sim.stdout} {sim.stderr}")
    if name == "checked_in_bid":
        wrong_marker = [arg if not arg.startswith("+EXIT_PC=") else "+EXIT_PC=fffffff0" for arg in command]
        timeout = run(wrong_marker, directory / "timeout.log")
        if timeout.returncode == 0 or "timeout waiting for ELF exit marker" not in timeout.stdout + timeout.stderr:
            raise AssertionError("missing ELF completion marker did not trip the HDL timeout")
        sim = run(command, directory / "sim.log")
        if sim.returncode:
            raise AssertionError(f"{name}: repeat failed after timeout test")

    iss_mem, rows, samples = reference(
        ram_bytes(itcm, ITCM_BYTES), initial_data, csr_path, symbols["_exit"],
        expected["status"], directory / "iss.csv",
    )
    if compare_traces(directory / "iss.csv", trace_path):
        raise AssertionError(f"{name}: retirement trace mismatch")
    final = ram_bytes(dump_path, DTCM_BYTES)
    reference_data = bytes(iss_mem.bytes[DTCM_BASE + i] for i in range(DTCM_BYTES))
    if final != reference_data:
        raise AssertionError(f"{name}: final DTCM contents disagree with the ISS")

    def load_result(symbol):
        return struct.unpack_from("<I", final, symbols[symbol] - DTCM_BASE)[0]

    for field, symbol in OUTPUT_SYMBOLS.items():
        if load_result(symbol) != expected[field]:
            raise AssertionError(f"{name}: {symbol} disagrees with packet oracle")

    sample_orders = sorted(samples)
    if len(sample_orders) != 2 or any(rows[i]["inst"] >> 20 != 0xC00 for i in sample_orders):
        raise AssertionError("expected exactly two RISC-V cycle reads")
    start, end = (samples[i] for i in sample_orders)
    cycles = end[0] - start[0]
    instructions = end[1] - start[1]
    if cycles <= 0 or instructions != sample_orders[1] - sample_orders[0]:
        raise AssertionError("invalid measurement bounds")
    if load_result("total_cycles") != cycles or load_result("cycles_per_message") != cycles:
        raise AssertionError("software cycle delta disagrees with independent clock counts")

    packet_reads = {
        row["mem_addr"] + lane
        for row in rows[sample_orders[0]:sample_orders[1]]
        for lane in range(4)
        if row["mem_rmask"] & (1 << lane) and PACKET_BASE <= row["mem_addr"] < PACKET_BASE + len(frame)
    }
    if packet_reads != {PACKET_BASE + i for i in range(42, 52)}:
        raise AssertionError("ELF did not read all runtime message fields through DTCM")
    print(f"PASS {name}: parse_and_update cycles={cycles} instructions={instructions}, "
          f"boot-to-exit retired={len(rows)}, exit={expected['status']}", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nm", default="llvm-nm")
    args = parser.parse_args()
    elf = ROOT / "sw/tick.elf"
    listing = subprocess.check_output([args.nm, "--defined-only", str(elf)], text=True)
    symbols = {name: int(address, 16) for address, _, name in (line.split() for line in listing.splitlines())}
    fixed = {
        "_start": RESET_PC,
        "_packet_image": PACKET_BASE,
        "_packet_limit": PACKET_BASE + 0x800,
        "_stack_bottom": STACK_BOTTOM,
        "_stack_top": DTCM_BASE + DTCM_BYTES,
    }
    if any(symbols[name] != address for name, address in fixed.items()):
        raise AssertionError("ELF linker map differs from TCM image map")
    _, segments = read_elf(elf)
    for segment in segments:
        if segment.flags & 1:
            for (word,) in struct.iter_unpack("<I", segment.contents):
                if validate_encoding(word) or word & 0x7F == 0x0B:
                    raise AssertionError(f"unsupported or custom executable encoding {word:#x}")
    for name, frame in fixtures():
        verify_case(name, frame, elf, symbols)
    print("PASS complete ordinary-load ELF, runtime fixtures, and independent measurement boundaries")


if __name__ == "__main__":
    main()
