#!/usr/bin/env python3
"""Run the two complete version 1 ELFs on the same synthetic replay batches."""

import argparse
import csv
import struct
import subprocess

from asm2hex import assemble

from elf2hex import DTCM_BASE, DTCM_BYTES, ITCM_BYTES, RESET_PC, ROOT, read_elf, tcm_images, write_hex
from rv32i_iss import ISS, Mem, PacketWindow, validate_encoding
from test_elf import ram_bytes
from test_pkt_v1 import GENERATION_BASE, OUT, SEEDS, check_trace_and_events, run_sim

RESULT_PATH = OUT / "comparison.csv"


def add_order(side, price, quantity, kind=b"A"):
    return struct.pack(">cBII", kind, side, price, quantity)


def batches():
    yield "empty", []
    fixture = (ROOT / "tests/fixtures/add_order.bin").read_bytes()
    yield "one_bid", [fixture[42:]]
    yield "mixed", [
        fixture[42:],
        add_order(1, 10200, 11),
        add_order(0, 10100, 99),
        add_order(1, 10150, 750),
        add_order(0, 22000, 45, b"D"),
        add_order(1, 100, 0),
        b"A\x00\x10",
        add_order(0, 10100, 7),
        add_order(1, 0xFFFFFFFF, 0x80000000),
    ]
    yield "all_rejected", [b"A", add_order(2, 1, 1), add_order(0, 0, 1), b""]


def strategy_oracle(frames):
    books = [{}, {}]
    rejected = 0
    fields = {"parsed_side": 0, "parsed_price": 0, "parsed_qty": 0}
    for message in frames:
        if len(message) != 10:
            rejected += 1
            continue
        kind, side, price, quantity = struct.unpack(">cBII", message)
        fields = {"parsed_side": side, "parsed_price": price, "parsed_qty": quantity}
        if kind != b"A" or side > 1 or not price or not quantity:
            rejected += 1
            continue
        books[side][price] = quantity
    return {
        **fields,
        "messages_seen": len(frames),
        "messages_rejected": rejected,
        "best_bid_price": max(books[0], default=0),
        "best_ask_price": min(books[1], default=0),
        "workload_status": 0,
    }, books


def load_elf(mode, nm):
    path = OUT / f"{mode}.elf"
    listing = subprocess.check_output([nm, "--defined-only", str(path)], cwd=ROOT, text=True)
    symbols = {name: int(address, 16) for address, _, name in
               (line.split() for line in listing.splitlines())}
    fields = []
    for segment in read_elf(path)[1]:
        if not segment.flags & 1:
            continue
        for (word,) in struct.iter_unpack("<I", segment.contents):
            if validate_encoding(word):
                raise AssertionError(f"{mode}: unsupported executable instruction {word:#x}")
            if word & 0x7F == 0x0B:
                fields.append((word >> 12) & 7)
    if set(fields) != ({5} if mode == "load" else {0, 2, 3, 4, 5}):
        raise AssertionError(f"{mode}: unexpected packet instruction classes {fields}")
    return tcm_images(path), symbols


def read_samples(path):
    samples = {}
    with path.open() as stream:
        for row in csv.DictReader(stream):
            key = int(row["order"])
            if key in samples:
                raise AssertionError("duplicated CSR sample")
            samples[key] = int(row["cycle"], 16), int(row["instret"], 16)
    return samples


def verify_elf(directory, elf, frames, seed, *, simulator=None):
    directory.mkdir(parents=True, exist_ok=True)
    (itcm, dtcm), symbols = elf
    image, data, dump = (directory / file for file in ("itcm.hex", "dtcm.hex", "final.hex"))
    write_hex(image, itcm, 0)
    write_hex(data, dtcm, 0)
    run_sim(directory, image, frames, seed, simulator=simulator,
            extra=(f"+DTCM={data}", f"+DUMP={dump}", f"+EXIT_PC={symbols['_exit']:08x}", "+EXIT_STATUS=0"))

    memory = Mem()
    memory.bytes.update({RESET_PC + n: byte for n, byte in enumerate(itcm)})
    memory.bytes.update({DTCM_BASE + n: byte for n, byte in enumerate(dtcm)})
    samples = read_samples(directory / "csr.csv")
    iss = ISS(memory, PacketWindow(frames), csr_events=samples, packet_v1=True)
    rows = []
    for _ in range(35000):
        rows.append(iss.step())
        if iss.halted:
            if rows[-1]["pc"] != symbols["_exit"] or iss.x[10] != 0:
                raise AssertionError("reference reached the wrong exit marker/status")
            break
    else:
        raise AssertionError("reference did not terminate")

    reads, releases = check_trace_and_events(directory, iss, rows)
    if releases != len(frames) or iss.pkt.valid or iss.packet_read_fault:
        raise AssertionError("workload did not cleanly release every message")
    if (directory / "state.txt").read_text().split() != ["0", "00000000", "00000000", "00000000", "0", "0"]:
        raise AssertionError("unexpected RTL terminal fault or context state")

    final = ram_bytes(dump, DTCM_BYTES)
    if final != bytes(memory.bytes[DTCM_BASE + n] for n in range(DTCM_BYTES)):
        raise AssertionError("DTCM differs from ISS")

    def load_result(key):
        return struct.unpack_from("<I", final, symbols[key] - DTCM_BASE)[0]

    expected_outputs, expected_books = strategy_oracle(frames)
    output = {key: load_result(key) for key in expected_outputs}
    if output != expected_outputs:
        raise AssertionError(f"{directory}: strategy results {output} != {expected_outputs}")

    for name, book in zip(("bids", "asks"), expected_books, strict=True):
        address = symbols[name] - DTCM_BASE
        slots = list(struct.iter_unpack("<II", final[address:address + 64 * 8]))
        expected_slots = list(book.items())
        expected_slots += [(0, 0)] * (64 - len(expected_slots))
        if slots != expected_slots:
            raise AssertionError(f"{directory}: {name} levels differ from the strategy oracle")

    orders = sorted(samples)
    if len(orders) != 2 or any(rows[order]["inst"] >> 20 != 0xC00 for order in orders):
        raise AssertionError("expected two cycle samples")
    start, end = (samples[order] for order in orders)
    cycles, instructions = end[0] - start[0], end[1] - start[1]
    if cycles <= 0 or instructions != orders[1] - orders[0]:
        raise AssertionError("invalid measurement interval")
    average = cycles // len(frames) if frames else 0
    if load_result("total_cycles") != cycles or load_result("cycles_per_message") != average:
        raise AssertionError("firmware counters differ from independent clock/retirement samples")
    if sum(row["pkt_pop"] for row in rows[orders[0]:orders[1]]) != len(frames):
        raise AssertionError("measurement interval did not include every release")
    return output, (cycles, instructions, reads, releases)


def check_empty_release_race(root, simulator):
    directory = root / "empty_release_race"
    directory.mkdir(parents=True, exist_ok=True)
    image = directory / "itcm.hex"
    program = assemble("pkt.pop\npkt.valid a0\npkt.lbu a1, 0(x0)\npkt.pop\nj .\n")
    write_hex(image, program.ljust(ITCM_BYTES, b"\0"), 0)
    run_sim(directory, image, [b"A"], 0, simulator=simulator,
            extra=("+RACE", f"+EXIT_PC={RESET_PC + 16:08x}", "+EXIT_STATUS=1"))
    releases = (directory / "release.txt").read_text().splitlines()
    if releases != [f"{GENERATION_BASE - 1:016x} 0 0", f"{GENERATION_BASE:016x} 1 3"]:
        raise AssertionError("empty POP released the frame being published")
    if (directory / "req.txt").read_text().splitlines() != ["0 1"]:
        raise AssertionError("published frame was not readable after empty POP")
    print("PASS owned CPU concurrent empty POP and first publication")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nm", default="llvm-nm")
    parser.add_argument("--owned", action="store_true", help="use the physical ownership hierarchy")
    args = parser.parse_args()
    root = ROOT / "sim/obj_owned" if args.owned else OUT
    simulator = root / "Vtb_owned_workload" if args.owned else None
    result_path = root / "comparison.csv" if args.owned else RESULT_PATH
    elfs = {mode: load_elf(mode, args.nm) for mode in ("load", "custom")}
    count = 0
    with result_path.open("w") as stream:
        writer = csv.writer(stream)
        writer.writerow(("batch", "seed", "mode", "cycles", "instructions", "reads", "releases"))
        for name, frames in batches():
            if args.owned and any(not message for message in frames):
                continue  # The ownership interface admits nonempty descriptors.
            for seed in ((0,) if args.owned else (0, *SEEDS)):
                results = {
                    mode: verify_elf(root / "workload" / name / str(seed) / mode, elf, frames, seed, simulator=simulator)
                    for mode, elf in elfs.items()
                }
                ordinary, custom = (results[mode] for mode in ("load", "custom"))
                if ordinary[0] != custom[0]:
                    raise AssertionError("ordinary and custom strategy outcomes differ")
                for mode, (_, metrics) in results.items():
                    writer.writerow((name, seed, mode, *metrics))
                    count += 1
                print(f"PASS {name} seed={seed}: load {ordinary[1][0]} cycles/{ordinary[1][1]} instructions, "
                      f"custom {custom[1][0]} cycles/{custom[1][1]} instructions")
    if args.owned:
        check_empty_release_race(root, simulator)
    print(f"PASS packet workload: {count} complete ELF runs; comparison saved to {result_path.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
