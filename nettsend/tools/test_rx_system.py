#!/usr/bin/env python3
"""Check linked firmware, MMIO effects, and packet ownership on raw frame replay."""

import argparse
import csv
from pathlib import Path
import random
import struct
import subprocess

from asm2hex import assemble
from elf2hex import DTCM_BASE, DTCM_BYTES, ITCM_BYTES, RESET_PC, ROOT, read_elf, tcm_images, write_hex
from rv32i_iss import validate_encoding
from test_elf import ram_bytes
from test_rx_feed import OVERFLOW, SYMBOLS, Replay, add, delete, ethernet, frame, mold
from tx_frame_oracle import Ticket, verify_frame


OUT = ROOT / "sim/obj_rx_system"
BASE = 0x40000000
FIRST = 0x0220F00DFFFFFFFC
STAGING = (BASE + 0x100, BASE + 0x104, BASE + 0x108)
SCENARIOS = ("mixed", "gap_resync", "overflow_resync", "checksum", "tx_backlog", "tx_inflight_fault")
TX_HOLD = {"gap_resync", "tx_backlog"}


def fixtures(name, seed):
    rng = random.Random(seed)
    oracle = Replay(16)
    inputs, source_bytes, rounds = [], {}, []
    records = []
    frame_count = 0

    def send(raw, wait=1, track=True):
        nonlocal frame_count
        frame_count += 1
        source_bytes[frame_count] = raw
        gap = rng.randrange(7) if wait == 1 else 0
        inputs.append(f"{round_no} {initial_sequence:x} {frame_count:x} {len(raw):x} {wait} {gap} 0 "
                      + " ".join(f"{b:02x}" for b in raw))
        if track:
            oracle.ingest(raw, frame_count, False)
            records.extend(oracle.queue)
            oracle.queue.clear()

    for round_no in range(1, 3 if name.endswith("_resync") else 2):
        before = len(records)
        initial_sequence = FIRST if round_no == 1 else FIRST + 0x2_0000002B
        oracle.config(initial_sequence)
        oracle.arm()
        armed_epoch = oracle.epoch
        if name == "overflow_resync" and round_no == 1:
            # Two frames own the parser and its pending record. The third
            # arrives while both are busy and aborts the earlier validation.
            for _ in range(3):
                send(frame(FIRST), wait=0, track=False)
            oracle.fault(OVERFLOW)
        elif name == "tx_backlog":
            send(frame(FIRST, [add(12, b"S", shares=120 + n, price=99000 + n) for n in range(10)]))
            send(ethernet(mold(oracle.seq, count=0xFFFF)), wait=2)
        elif name == "tx_inflight_fault":
            send(frame(FIRST, [add(12, b"S", shares=131, price=104400)]))
            send(frame(oracle.seq + 1), wait=3)
        elif round_no == 2:
            # No eligible ticket in the second round, so stale staging is visible.
            send(frame(initial_sequence, [add(12, b"B", shares=1200, price=99200), delete(), add(500, b"S", shares=12)]))
            send(ethernet(mold(oracle.seq, count=0xFFFF)), wait=2)
        else:
            send(frame(FIRST, eth_type=0x86DD))
            send(frame(FIRST))
            first = frame(FIRST, [add(12, b"S", shares=131, price=104400), delete(),
                                  add(500, b"B", price=98123), add(700, b"S")])
            send(first)
            send(frame(oracle.seq, [add(500, b"S", shares=313, price=104900),
                                    add(12, b"S", shares=80), delete()], udp_check="zero"), wait=0)
            send(first)
            send(frame(oracle.seq, [delete(), add(733)]))
            send(frame(oracle.seq, [add(12, b"S", price=0xFFFFFFFE), add(500, b"S", shares=0),
                                    add(500, b"S", shares=250, price=104912)]))
            if name == "gap_resync":
                send(frame(oracle.seq + 1), wait=2)
            elif name == "checksum":
                send(frame(oracle.seq, [add(12), delete()], udp_check="bad"), wait=2)
            else:
                send(ethernet(mold(oracle.seq, count=0xFFFF)), wait=2)
        rounds.append((armed_epoch, oracle.epoch, oracle.faults, frame_count, oracle.stats.copy(), records[before:]))
    return inputs, source_bytes, rounds


def elf(mode, nm, directory=OUT):
    path = directory / f"{mode}.elf"
    listing = subprocess.check_output([nm, "--defined-only", str(path)], cwd=ROOT, text=True)
    symbols = {name: int(address, 16) - DTCM_BASE
               for address, _, name in (line.split() for line in listing.splitlines())}
    custom = set()
    for segment in read_elf(path)[1]:
        if segment.flags & 1:
            for (word,) in struct.iter_unpack("<I", segment.contents):
                if validate_encoding(word, enable_send=True):
                    raise AssertionError(f"{mode}: unsupported instruction {word:#x}")
                if word & 0x7F == 0x0B:
                    custom.add((word >> 12) & 7)
    assert custom == ({5, 6} if mode == "load" else {0, 2, 3, 4, 5, 6}), custom
    return (*tcm_images(path), symbols)


def simulate(directory, program, data, exit_pc, *, replay=None, fault=None, hold_tx=False, hold_inflight=False,
             decision_address=None, reset_replay=False):
    directory.mkdir(parents=True, exist_ok=True)
    write_hex(directory / "itcm.hex", program, 0)
    write_hex(directory / "dtcm.hex", data, 0)
    artifacts = dict(ITCM="itcm.hex", DTCM="dtcm.hex", DUMP="final.hex",
                     EFFECTS="effects.txt", TRACE="trace.txt", CSR_EVENTS="csr.csv")
    args = [f"+{kind}={directory / file}" for kind, file in artifacts.items()]
    if replay is not None:
        fixture = directory / "frames.txt"
        fixture.write_text("\n".join(replay) + "\n")
        args.append(f"+FRAMES={fixture}")
    if fault is not None:
        code, pc, address = fault
        args.extend((f"+FAULT={code}", f"+FAULT_PC={pc:08x}", f"+FAULT_ADDRESS={address:08x}"))
    if hold_tx:
        args.append("+HOLD_TX")
    if hold_inflight:
        args.append("+HOLD_INFLIGHT")
    if decision_address is not None:
        args.extend((f"+METRICS={directory / 'metrics.txt'}", f"+DECISION_ADDR={decision_address:08x}",
                     "+MAX_CYCLES=1000000"))
    if reset_replay:
        args.append("+RESET_REPLAY")
    proc = subprocess.run([str(OUT / "Vtb_rx_system"), f"+EXIT_PC={exit_pc:08x}", *args],
                          cwd=ROOT, capture_output=True, text=True, timeout=40)
    (directory / "sim.log").write_text(proc.stdout + proc.stderr)
    if proc.returncode:
        raise AssertionError(f"{directory}\n{proc.stdout}{proc.stderr}")
    trace = [tuple(map(lambda s: int(s, 16), line.split()[1:]))
             for line in (directory / "trace.txt").read_text().splitlines()]
    effects = [line.split() for line in (directory / "effects.txt").read_text().splitlines()]
    image = ram_bytes(directory / "final.hex", DTCM_BYTES)
    return image, trace, effects


def joined(low, high):
    return low | high << 32


def verify(directory, mode, build, scenario, *, hold_tx, hold_inflight):
    inputs, source_bytes, rounds = scenario
    itcm, original, symbols = build
    dtcm = bytearray(original)
    struct.pack_into("<I", dtcm, symbols["replay_rounds"], len(rounds))
    image, trace, effects = simulate(directory, itcm, dtcm, symbols["_exit"] + DTCM_BASE,
                                     replay=inputs, hold_tx=hold_tx, hold_inflight=hold_inflight)
    timestamps = {int(event[1], 16): int(event[2], 16) for event in effects if event[0] == "F"}
    assert set(timestamps) == set(source_bytes)
    snapshots, output_frames = [], []
    for event in effects:
        if event[0] == "T":
            output_frames.append((int(event[1], 16), bytes.fromhex(event[2])))
        elif event[0] == "H":
            snapshot = tuple(int(value, 16) for value in event[1:])
            assert snapshot[2] == len(output_frames), (directory, snapshot, output_frames)
            snapshots.append(snapshot)
    assert len(snapshots) == len(rounds)
    control = [(kind, int(rest[0], 16)) for kind, *rest in effects if kind in ("A", "C", "D")]
    assert control == [event for arm, *_ in rounds for event in [("C", arm - 1), ("A", arm)]], control
    packet_events = [(kind, tuple(int(word, 16) for word in rest))
                     for kind, *rest in effects if kind in ("R", "P")]

    with (directory / "csr.csv").open() as stream:
        samples = [(int(row["order"]), int(row["cycle"], 16), int(row["instret"], 16))
                   for row in csv.DictReader(stream)]
    assert len(samples) == 4 * len(rounds)
    assert [(trace[order][1] >> 20) for order, _, _ in samples] == [0xC00, 0xC02, 0xC00, 0xC02] * len(rounds)

    message_count = 0
    successful = rejected = held_high_water = 0
    measured = []
    records_seen, expected_packet_events, expected_stores = [], [], []
    expected_attempts, expected_launches = [], []
    for number, (_, epoch, fault, frame_count, stats, records) in enumerate(rounds):
        staged_price = staged_qty = held_commands = 0
        for item in records:
            raw = source_bytes[item.frame]
            offset = item.offset
            side = raw[offset + 19]
            shares = struct.unpack_from("!I", raw, offset + 20)[0]
            price = struct.unpack_from("!I", raw, offset + 32)[0]
            proposal = min(shares, 150) if side == ord("S") and shares >= 100 and 0 < price <= 105000 else 0
            timestamp = timestamps[item.frame]
            symbol = int.from_bytes(SYMBOLS[item.locate], "little")
            send_result = send_reason = 0
            if proposal:
                staged_price, staged_qty = price, proposal
                expected_stores.extend(zip(STAGING, (0, price, proposal), strict=True))
                if item.locate == 500 and price > 104910:
                    send_reason = 4
                elif hold_tx and held_commands >= 8:
                    send_reason = 1
                else:
                    send_result = 1
                    successful += 1
                    if hold_tx:
                        held_commands += 1
                    else:
                        expected_launches.append((successful, item.seq, item.epoch, symbol, timestamp, 0, price, proposal))
                rejected += not send_result
                expected_attempts.append((item.seq, item.epoch, send_result, send_reason))
            words = struct.unpack_from("<13I", image, symbols["replay_records"] + 52 * message_count)
            actual = (joined(*words[:2]), joined(*words[2:4]), joined(*words[4:6]), *words[6:])
            expect = (item.seq, timestamp, symbol, (item.locate << 16) | ord("A"), side, shares, price, proposal,
                      send_result, send_reason)
            assert actual == expect, (directory, actual, expect)
            records_seen.append((actual[0], *actual[2:]))

            fields = [(0, 1), (19, 1)]
            if mode == "load":
                fields.extend((field, 1) for field in list(range(20, 24)) + list(range(32, 36)))
            else:
                fields.extend(((20, 4), (32, 4)))
            expected_packet_events.extend(("R", (item.seq, item.epoch, at, width)) for at, width in fields)
            expected_packet_events.append(("P", (item.seq, item.epoch)))
            message_count += 1

        _, start_cycle, _ = samples[4 * number]
        _, _, start_instructions = samples[4 * number + 1]
        _, end_cycle, _ = samples[4 * number + 2]
        _, _, end_instructions = samples[4 * number + 3]
        cycles, instructions = end_cycle - start_cycle, end_instructions - start_instructions
        assert cycles > instructions > 0
        result = struct.unpack_from("<35I", image, symbols["replay_results"] + 140 * number)
        expected_header = (fault, epoch, 4 if fault else 0, len(records), cycles, instructions, 0, staged_price, staged_qty)
        assert result[:9] == expected_header, (directory, result[:9], expected_header)
        telemetry = tuple(joined(lo, hi) for lo, hi in zip(result[9::2], result[10::2], strict=True))
        rx_high_water, tx_high_water, wire_packets = snapshots[number]
        if hold_tx:
            held_high_water = max(held_commands, held_high_water)
            assert tx_high_water == held_high_water
        expected_telemetry = (
            frame_count, stats["accepted_frames"], stats["invalid_frames"], stats["overflow"],
            stats["messages_filtered"], stats["gaps"] + stats["overlaps"] + stats["session_faults"],
            message_count, 0, successful, rejected, wire_packets, rx_high_water, tx_high_water,
        )
        assert telemetry == expected_telemetry, (directory, telemetry, expected_telemetry)
        measured.append((len(records), cycles, instructions, rx_high_water, tx_high_water))

    stores = [(addr, wdata) for _, _, addr, _, mask, _, wdata in trace if mask and addr in STAGING]
    assert stores == expected_stores, (directory, stores, expected_stores)
    assert packet_events == expected_packet_events, (directory, packet_events, expected_packet_events)
    observed_attempts = [tuple(int(value, 16) for value in row[1:]) for row in effects if row[0] == "S"]
    assert observed_attempts == expected_attempts, (directory, observed_attempts, expected_attempts)
    launches = [tuple(int(value, 16) for value in row[1:]) for row in effects if row[0] == "L"]
    assert [row[:-1] for row in launches] == expected_launches, (directory, launches, expected_launches)
    assert len(output_frames) == len(launches), (directory, output_frames, launches)
    for launch, (ticket_id, raw) in zip(launches, output_frames, strict=True):
        ticket = Ticket(*launch[:-1])
        assert ticket_id == ticket.ticket_id and launch[-1] > ticket.ingress, (directory, launch)
        verify_frame(raw, ticket)
    if hold_inflight:
        wire_events = [(row[0], int(row[1], 16)) for row in effects if row[0] in ("L", "I", "T")]
        assert wire_events == [("L", 1), ("I", 1), ("T", 1)], (directory, wire_events)
    assert struct.unpack_from("<I", image, symbols["replay_messages"]) == (message_count,)
    return records_seen, measured


def cpu_fault_cases():
    prefix = "lui t0, 0x40000000\naddi t1, x0, 1\nsw t1, 0x104(t0)\n"
    for name, instruction, code, address in (
        ("subword_read", "lbu t2, 4(t0)", 4, BASE + 4),
        ("subword_control", "sb t1, 0x200(t0)", 4, BASE + 0x200),
        ("misaligned", "lw t2, 2(t0)", 3, BASE + 2),
        ("readonly_store", "sw t1, 0(t0)", 4, BASE),
        ("writeonly_read", "lw t2, 0x204(t0)", 4, BASE + 0x204),
        ("map_hole", "lw t2, 0x368(t0)", 4, BASE + 0x368),
        ("invalid_resync", "sw x0, 0x204(t0)", 4, BASE + 0x204),
        ("arm_without_resync", "sw t1, 0x200(t0)", 4, BASE + 0x200),
    ):
        prefix_size = len(assemble(prefix))
        program = assemble(prefix + instruction + "\nsw t1, 0x108(t0)\nj .\n")
        address_of_fault = RESET_PC + prefix_size
        image, trace, effects = simulate(OUT / name, program.ljust(ITCM_BYTES, b"\0"),
            bytes(DTCM_BYTES), RESET_PC + len(program) - 4, fault=(code, address_of_fault, address))
        assert [row[0] for row in trace] == list(range(RESET_PC, address_of_fault, 4)), trace
        stores = [(addr, data) for _, _, addr, _, mask, _, data in trace if mask]
        assert stores == [(BASE + 0x104, 1)] and image == bytes(DTCM_BYTES) and not effects
        print(f"PASS integrated architectural fault {name}")

    prefix = """lui t0, 0x40000000
        addi t1, x0, 1
        sw t1, 0x204(t0)
        sw t1, 0x200(t0)
    wait_context:
        lw t2, 4(t0)
        andi t2, t2, 1
        beq t2, x0, wait_context
        sw x0, 0x200(t0)
        """
    raw = frame(FIRST, [add(12)])
    replay = [f"1 {FIRST:x} 1 {len(raw):x} 0 0 0 " + " ".join(f"{b:02x}" for b in raw)]
    bad_pc = RESET_PC + len(assemble(prefix))
    program = assemble(prefix + "sw t1, 0x204(t0)\nsw t1, 0x108(t0)\nj .\n")
    _, trace, events = simulate(OUT / "resync_occupied", program.ljust(ITCM_BYTES, b"\0"),
        bytes(DTCM_BYTES), RESET_PC + len(program) - 4, replay=replay, fault=(4, bad_pc, BASE + 0x204))
    assert trace[-1][0] == bad_pc - 4
    assert [event[0] for event in events if event[0] != "F"] == ["C", "A", "D"]
    print("PASS integrated RESYNC rejected while a descriptor remains")


def packet_fault_counter():
    program = assemble("""lui t0, 0x40000000
        pkt.lbu t1, 0(x0)
        lui t3, 0xaaab7000
        lbu t1, 0(t3)
        pkt.pop
        lw t1, 4(t0)
        lw t2, 0x300(t0)
        lw t2, 0x338(t0)
        lw t3, 0x330(t0)
        lui t4, 0xaaab0000
        sw t1, 0(t4)
        sw t2, 4(t4)
        sw t3, 8(t4)
        addi a0, x0, 0
        j .
        """)
    image, _, effects = simulate(OUT / "packet_fault_counter", program.ljust(ITCM_BYTES, b"\0"),
        bytes(DTCM_BYTES), RESET_PC + len(program) - 4)
    assert struct.unpack_from("<3I", image) == (8, 2, 0)
    assert [effect[0] for effect in effects] == ["H"], effects
    print("PASS integrated read-fault counter and empty POP")


def send_admission_checks():
    program = assemble("""lui s0, 0x40000000
        lui s1, 0xaaab0000
        li t0, 1
        sw t0, 0x204(s0)
        sw t0, 0x200(s0)
    wait_context:
        pkt.valid t0
        beq t0, x0, wait_context
        li t0, 104000
        sw t0, 0x104(s0)
        li t0, 120
        sw t0, 0x108(s0)
        net.send t1
        lw t2, 0x01c(s0)
        sw t1, 0(s1)
        sw t2, 4(s1)
        net.send t1
        lw t2, 0x01c(s0)
        sw t1, 8(s1)
        sw t2, 12(s1)
        pkt.lw t0, 34(x0)
        net.send t1
        lw t2, 0x01c(s0)
        sw t1, 16(s1)
        sw t2, 20(s1)
        pkt.pop
        sw x0, 0x200(s0)
        net.send t1
        lw t2, 0x01c(s0)
        sw t1, 24(s1)
        sw t2, 28(s1)
        lw t2, 0x030(s0)
        sw t2, 32(s1)
        lw t0, 0x300(s0)
        lw t2, 0x340(s0)
        lw t3, 0x348(s0)
        sw t2, 36(s1)
        sw t3, 40(s1)
        li a0, 0
        j .
        """)
    raw = frame(FIRST, [add(12)])
    replay = [f"1 {FIRST:x} 1 {len(raw):x} 0 0 0 " + " ".join(f"{b:02x}" for b in raw)]
    image, _, effects = simulate(OUT / "send_admission", program.ljust(ITCM_BYTES, b"\0"),
        bytes(DTCM_BYTES), RESET_PC + len(program) - 4, replay=replay, hold_tx=True)
    assert struct.unpack_from("<11I", image) == (1, 0, 0, 5, 0, 3, 0, 2, 0, 1, 3), effects
    observed = [tuple(int(value, 16) for value in event[-2:]) for event in effects if event[0] == "S"]
    assert observed == [(1, 0), (0, 5), (0, 3), (0, 2)] and not any(row[0] == "L" for row in effects)
    print("PASS integrated SEND duplicate, sticky read fault and explicit disarm")


def coordinated_reset():
    program = assemble("""lui s0, 0x40000000
        lui s1, 0xaaab0000
        li t0, 1
        sw t0, 0x204(s0)
        sw t0, 0x200(s0)
    wait_descriptor:
        pkt.valid t0
        beq t0, x0, wait_descriptor
        li t0, 104000
        sw t0, 0x104(s0)
        li t0, 120
        sw t0, 0x108(s0)
        net.send t1
        sw t1, 0(s1)
        pkt.pop
    wait_for_close:
        lw t1, 4(s0)
        andi t1, t1, 2
        bne t1, x0, wait_for_close
        lw t1, 0x300(s0)
        sw t1, 4(s1)
        lw t1, 0x330(s0)
        sw t1, 8(s1)
        lw t1, 0x340(s0)
        sw t1, 12(s1)
        lw t1, 0x350(s0)
        sw t1, 16(s1)
        addi a0, x0, 0
        j .
    """)
    second = FIRST + 0x1_00000007
    replay = []
    for round_no, tag, seq, wait, raw in (
        (1, 1, FIRST, 0, frame(FIRST, [add(12)])),
        (2, 2, second, 0, frame(second, [add(500)])),
        (2, 3, second, 5, ethernet(mold(second + 1, count=0xFFFF))),
    ):
        replay.append(f"{round_no} {seq:x} {tag:x} {len(raw):x} {wait} 0 0 " + raw.hex(" "))
    image, _, effects = simulate(OUT / "coordinated_reset", program.ljust(ITCM_BYTES, b"\0"),
        bytes(DTCM_BYTES), RESET_PC + len(program) - 4, replay=replay, reset_replay=True)
    assert struct.unpack_from("<5I", image) == (1, 2, 1, 1, 1)
    wire = [row for row in effects if row[0] in ("L", "U", "T")]
    assert [row[0] for row in wire] == ["L", "U", "L", "T"]
    assert all(int(row[1], 16) == 1 for row in wire)
    launches = [tuple(int(word, 16) for word in row[1:]) for row in wire if row[0] == "L"]
    assert [entry[1] for entry in launches] == [FIRST, second]
    ticket = Ticket(*launches[1][:-1])
    assert ticket == Ticket(1, second, 1, int.from_bytes(SYMBOLS[500], "little"), ticket.ingress, 0, 104000, 120)
    timestamps = {int(row[1], 16): int(row[2], 16) for row in effects if row[0] == "F"}
    assert ticket.ingress == timestamps[2]
    verify_frame(bytes.fromhex(wire[-1][2]), ticket)
    print("PASS coordinated reset aborted a partial packet and replay restarted cleanly")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nm", default="llvm-nm")
    parser.add_argument("--seeds", type=int, nargs="+", default=(2, 5, 9))
    args = parser.parse_args()
    builds = {mode: elf(mode, args.nm) for mode in ("load", "custom")}
    reports = []
    cpu_fault_cases()
    packet_fault_counter()
    send_admission_checks()
    coordinated_reset()
    for scenario in SCENARIOS:
        for seed in args.seeds:
            shared = fixtures(scenario, seed)
            records = []
            for mode, build in builds.items():
                output, measurements = verify(OUT / scenario / str(seed) / mode, mode, build, shared,
                                              hold_tx=scenario in TX_HOLD, hold_inflight=scenario == "tx_inflight_fault")
                records.append(output)
                for round_index, stats in enumerate(measurements, start=1):
                    reports.append((scenario, seed, mode, round_index, *stats))
                print(f"PASS {scenario} seed={seed} {mode} firmware messages={len(output)} rounds={len(measurements)}")
            assert records[0] == records[1], (scenario, seed)
    with (OUT / "comparison.csv").open("w", newline="") as stream:
        writer = csv.writer(stream)
        writer.writerow(("scenario", "seed", "mode", "round", "messages", "cycles", "instructions",
                         "rx_queue_high_water", "tx_queue_high_water"))
        writer.writerows(reports)
    print(f"PASS receive system: {len(SCENARIOS) * len(args.seeds) * len(builds)} complete ELF runs")


if __name__ == "__main__":
    main()
