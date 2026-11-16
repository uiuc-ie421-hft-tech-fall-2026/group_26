#!/usr/bin/env python3
"""Compare a single UVM reset epoch against the independent NettSend ISS."""

import argparse
import csv
import sys
from pathlib import Path

from rv32i_iss import CoreFault, ISS, Mem, PacketWindow, RESET_PC


FIELDS = ("order", "pc", "next_pc", "inst", "rd", "rd_wdata", "mem_addr", "mem_rmask",
          "mem_wmask", "mem_wdata", "mem_rdata", "pkt_pop")
DECIMAL = {"order", "rd", "pkt_pop"}


def read_rows(path, fields):
    with path.open(newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != list(fields):
            raise ValueError(f"{path}: expected columns {','.join(fields)}")
        rows = []
        for line, row in enumerate(reader, 2):
            if None in row or any(row[key] is None for key in fields):
                raise ValueError(f"{path}:{line}: malformed row")
            try:
                rows.append({key: int(row[key], 10 if key in DECIMAL else 16)
                             for key in fields})
            except ValueError as exc:
                raise ValueError(f"{path}:{line}: invalid or unknown value") from exc
        return rows


def compare(args):
    actual = read_rows(args.trace, FIELDS)
    status_fields = ("halted", "code", "pc", "inst", "value", "terminator", "reset_interrupted")
    # Status counters are decimal; fault payloads are hexadecimal.
    with args.status.open(newline="") as stream:
        reader = csv.DictReader(stream)
        if reader.fieldnames != list(status_fields):
            raise ValueError(f"{args.status}: invalid status columns")
        statuses = list(reader)
    if len(statuses) != 1 or None in statuses[0] or any(statuses[0][k] is None for k in status_fields):
        raise ValueError("expected exactly one complete status record")
    status = {k: int(statuses[0][k], 16 if k in ("pc", "inst", "value") else 10)
              for k in status_fields}
    if status["reset_interrupted"]:
        raise ValueError("a reset interrupted the logged epoch")
    if not status["halted"] and not status["terminator"]:
        raise ValueError("run ended without halt or retired jal x0,0 terminator")

    samples = read_rows(args.csr, ("order", "cycle", "instret"))
    csr_events = {}
    for row in samples:
        if row["order"] in csr_events:
            raise ValueError(f"duplicate CSR sample for order {row['order']}")
        csr_events[row["order"]] = row["cycle"], row["instret"]
    memory = Mem()
    memory.load_hex32(args.mem, args.base)
    for path in args.data:
        memory.load_hex32(path, 0)
    iss = ISS(memory, PacketWindow([p.read_bytes() for p in args.pkt]),
              csr_events=csr_events, initial_instret=args.initial_instret,
              imem_faults=args.imem_fault, dmem_faults=args.dmem_fault)
    expected, fault = [], None
    for _ in range(args.max_inst):
        try:
            expected.append(iss.step())
        except CoreFault as exc:
            fault = exc
            break
        if iss.halted:
            break
    else:
        raise ValueError("ISS did not terminate before instruction limit")

    errors = []
    for index, (ref, dut) in enumerate(zip(expected, actual)):
        for field in FIELDS:
            if ref[field] != dut[field]:
                errors.append(f"retirement {index} {field}: expected {ref[field]:#x}, got {dut[field]:#x}")
                if len(errors) >= 20:
                    break
        if len(errors) >= 20:
            break
    if len(actual) != len(expected):
        errors.append(f"retirement count: expected {len(expected)}, got {len(actual)}")
    expected_fault = (fault.code, fault.pc, fault.inst, fault.value) if fault else (0, 0, 0, 0)
    actual_fault = tuple(status[k] for k in ("code", "pc", "inst", "value"))
    if actual_fault != expected_fault:
        errors.append(f"fault: expected {expected_fault}, got {actual_fault}")
    if bool(status["halted"]) != bool(fault):
        errors.append(f"halted: expected {bool(fault)}, got {bool(status['halted'])}")
    if bool(status["terminator"]) != bool(iss.halted):
        errors.append("terminator does not match ISS outcome")
    if errors:
        raise ValueError("\n".join(errors))
    print(f"PASS ISS comparison: {len(expected)} retirements, fault={expected_fault[0]}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mem", type=Path, required=True, help="initial instruction image")
    parser.add_argument("--data", type=Path, action="append", default=[], help="initial data hex with @ byte addresses")
    parser.add_argument("--base", type=lambda x: int(x, 0), default=RESET_PC)
    parser.add_argument("--trace", type=Path, default=Path("uvm_trace.csv"))
    parser.add_argument("--csr", type=Path, default=Path("uvm_csr.csv"))
    parser.add_argument("--status", type=Path, default=Path("uvm_status.csv"))
    parser.add_argument("--pkt", type=Path, action="append", default=[])
    parser.add_argument("--imem-fault", type=lambda x: int(x, 0), action="append", default=[])
    parser.add_argument("--dmem-fault", type=lambda x: int(x, 0), action="append", default=[])
    parser.add_argument("--initial-instret", type=lambda x: int(x, 0), default=0)
    parser.add_argument("--max-inst", type=int, default=100000)
    args = parser.parse_args()
    try:
        compare(args)
    except (OSError, ValueError, RuntimeError) as exc:
        print(f"FAIL ISS comparison: {exc}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
