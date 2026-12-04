#!/usr/bin/env python3
"""Open-loop receive-to-ticket replay with event and wire-format scoreboards."""

import argparse
from collections import defaultdict
import csv
from dataclasses import dataclass
import hashlib
import math
from pathlib import Path
import platform
import random
import struct
import subprocess

from elf2hex import DTCM_BASE, ROOT
from test_rx_feed import OVERFLOW, SYMBOLS, Replay, add, delete, ethernet, frame, mold
from test_rx_system import FIRST, elf, joined, simulate
from tx_frame_oracle import Ticket, verify_frame


OUT = ROOT / "sim/obj_replay"
STEADY = (1200, 900, 700, 600, 540, 520, 500, 480, 450, 420, 400, 380, 360, 300, 220, 112, 48)
PAIRED = (900, 640, 600, 560, 520, 480, 440, 400, 360, 220)
PAIR_GAP = 32
DATA_BYTES = 16
METRICS = (
    "validation", "queue_wait", "dispatch", "handler", "handler_instructions",
    "context_to_release", "strategy_to_enqueue", "enqueue_to_egress", "receive_to_egress",
)
MESSAGE_FIELDS = (
    "mode", "shape", "period", "seed", "epoch", "sequence", "tag", "ticket_id",
    "t0", "t1", "t2", "handler_start", "t3", "t4", "t5", "release", "send_attempted",
    "disposition", "staged_quantity", *METRICS,
)
FINAL_FIELDS = (
    "time", "fault", "next_sequence", "rx_frames", "captured_frames", "capture_overflows", "rx_overflows",
    "accepted_frames", "admitted_messages", "filtered_messages", "released_messages", "send_successes",
    "send_rejections", "tx_packets", "rx_high_water", "tx_high_water", "end_sessions",
)


@dataclass(frozen=True)
class Dataset:
    frames: list
    sequence_ends: list
    groups: list
    filtered: list
    digest: str


def corpus(seed, count):
    rng = random.Random(seed)
    frames, groups, ends, filtered = [], [], [], []
    oracle = Replay(16)
    oracle.config(FIRST)
    oracle.arm()
    digest = hashlib.sha256()

    def order(locate, side=b"S", shares=None):
        quantity = rng.randrange(100, 500) if shares is None else shares
        return add(locate, side, quantity, rng.randrange(99000, 104900))

    layouts = (
        lambda: [order(12), delete(), order(500, b"B")],
        lambda: [order(500), order(12, shares=35)],
        lambda: [delete(), order(733)],
        lambda: [order(12), order(500), delete(), order(12, b"B")],
        lambda: [order(500)],
        lambda: [order(12), order(500), order(12)],
    )
    for n in range(count):
        raw = frame(oracle.seq, layouts[n % len(layouts)](), udp_check="zero" if n % 3 == 0 else "valid")
        frames.append(raw)
        digest.update(struct.pack("!H", len(raw)) + raw)
        oracle.ingest(raw, n + 1, False)
        assert not oracle.faults
        groups.append(list(oracle.queue))
        ends.append(oracle.seq)
        filtered.append(oracle.stats["messages_filtered"])
        oracle.queue.clear()
    return Dataset(frames, ends, groups, filtered, digest.hexdigest())


def schedule(dataset, shape, period):
    size = len(dataset.frames)
    if shape == "paired":
        ticks = [(i // 2) * (2 * period) + (i % 2) * PAIR_GAP for i in range(size)]
    else:
        ticks = [i * period for i in range(size)]
    window = size * period
    if any(tick + math.ceil(len(raw) / DATA_BYTES) > deadline for raw, tick, deadline in
           zip(dataset.frames, ticks, ticks[1:] + [window], strict=True)):
        raise ValueError("schedule overlaps beats on the receive port")
    lines = [f"1 {FIRST:x} {tag:x} {len(raw):x} 4 {tick} 0 " + raw.hex(" ")
             for tag, (raw, tick) in enumerate(zip(dataset.frames, ticks, strict=True), 1)]
    close = ethernet(mold(dataset.sequence_ends[-1], count=0xFFFF))
    lines.append(f"1 {FIRST:x} {size + 1:x} {len(close):x} 5 0 0 " + close.hex(" "))
    return lines, ticks, window


def collect(path):
    events = defaultdict(list)
    for tag, *fields in (line.split() for line in path.read_text().splitlines()):
        events[tag].append(tuple(int(word, 16) for word in fields))
    return events


def by_message(rows):
    keyed = {(epoch, sequence): rest for epoch, sequence, *rest in rows}
    assert len(keyed) == len(rows), "repeated measurement event"
    return keyed


def fields(dataset, item):
    raw = dataset.frames[item.frame - 1]
    side = raw[item.offset + 19]
    shares = struct.unpack_from("!I", raw, item.offset + 20)[0]
    price = struct.unpack_from("!I", raw, item.offset + 32)[0]
    quantity = min(shares, 150) if side == ord("S") and shares >= 100 and 0 < price <= 105000 else 0
    return side, shares, price, quantity


def verify(directory, mode, build, dataset, shape, period, seed):
    fixture, ticks, window = schedule(dataset, shape, period)
    program, original, symbols = build
    image, _, effects = simulate(
        directory, program, original, symbols["_exit"] + DTCM_BASE, replay=fixture,
        decision_address=DTCM_BASE + symbols["replay_records"] + 40,
    )
    log = collect(directory / "metrics.txt")
    final_fields, = log["Z"]
    final = dict(zip(FINAL_FIELDS, final_fields, strict=True))
    count = len(ticks)
    fault = final["fault"]
    assert fault in (0, OVERFLOW), final
    first_fault = log["X"][0][0] if fault else None
    assert len(log["X"]) == int(bool(fault)) and (not fault or log["X"][0][1] == fault), log["X"]
    assert [(tag, int(rest[0], 16)) for tag, *rest in effects if tag in ("A", "C", "D")] == [("C", 0), ("A", 1)]

    ingress = [(int(row[1], 16), int(row[2], 16)) for row in effects if row[0] == "F"]
    origin = ingress[0][1]
    assert ingress[:count] == [(i, origin + tick) for i, tick in enumerate(ticks, 1)]
    assert final["rx_frames"] == len(ingress) == count + int(not fault)
    assert final["end_sessions"] == int(not fault)
    assert fault or (ingress[-1][0] == count + 1 and ingress[-1][1] > ingress[count - 1][1])
    assert final["captured_frames"] + final["capture_overflows"] == final["rx_frames"]
    assert final["rx_overflows"] >= final["capture_overflows"]
    assert bool(final["rx_overflows"]) == bool(fault)

    # The ordered feed must accept a prefix before its fail-stop. Reparse the
    # bytes in that prefix and check every descriptor, including filter accounting.
    accepted = final["accepted_frames"]
    assert 0 <= accepted <= count and (fault or accepted == count)
    assert final["next_sequence"] == (dataset.sequence_ends[accepted - 1] if accepted else FIRST)
    assert final["filtered_messages"] == (dataset.filtered[accepted - 1] if accepted else 0)
    items = [request for group in dataset.groups[:accepted] for request in group]
    keys = [(item.epoch, item.seq) for item in items]
    assert final["admitted_messages"] == final["released_messages"] == len(items)
    for event in ("V", "Q", "B", "D", "P"):
        assert [row[:2] for row in log[event]] == keys, (event, log[event], keys)
    reads = [tuple(int(word, 16) for word in row[1:]) for row in effects if row[0] == "R"]
    field_reads = [(0, 1), (19, 1)]
    if mode == "load":
        field_reads += [(at, 1) for start in (20, 32) for at in range(start, start + 4)]
    else:
        field_reads += [(20, 4), (32, 4)]
    assert reads == [(item.seq, item.epoch, off, width) for item in items for off, width in field_reads]
    publications, heads, begin, decisions, releases, attempts, enqueue = (
        by_message(log[tag]) for tag in ("V", "Q", "B", "D", "P", "N", "E")
    )
    status_reads = defaultdict(list)
    for epoch, seq, tick, armed in log["J"]:
        assert armed == int(first_fault is None or tick <= first_fault)
        status_reads[epoch, seq].append(tick)

    send_results, launches, wire = [], [], []
    snapshot_transmissions = []
    for tag, *words in effects:
        if tag in ("S", "L"):
            (send_results if tag == "S" else launches).append(tuple(int(w, 16) for w in words))
        elif tag == "T":
            wire.append((int(words[0], 16), bytes.fromhex(words[1])))
        elif tag == "H":
            assert int(words[2], 16) == len(wire)
            snapshot_transmissions.append(len(wire))
    assert len(snapshot_transmissions) == 1
    assert len(wire) == len(launches) == final["tx_packets"]
    launched_by_key = {}
    for launch, (identity, raw) in zip(launches, wire, strict=True):
        ticket = Ticket(*launch[:-1])
        key = (ticket.epoch, ticket.sequence)
        assert key not in launched_by_key and identity == ticket.ticket_id
        verify_frame(raw, ticket)
        launched_by_key[key] = ticket, launch[-1]
    successful = rejected = 0
    observed_attempts = []
    wanted_enqueues = []
    launch_ticks = {tick for _, tick in launched_by_key.values()}
    rows = []
    for index, item in enumerate(items):
        key = (item.epoch, item.seq)
        side, shares, price, proposed = fields(dataset, item)
        t1, t0, tag = publications[key]
        t2, = heads[key]
        start, initial_order = begin[key]
        t3, last_order, staged_qty = decisions[key]
        released, = releases[key]
        assert (tag, t0) == ingress[item.frame - 1]
        assert t0 <= t1 <= t2 <= start <= t3 <= released
        assert last_order >= initial_order
        sample = status_reads[key][-1]
        assert start <= sample <= t3
        staged = proposed if first_fault is None or sample <= first_fault else 0
        assert staged == staged_qty
        symbol = int.from_bytes(SYMBOLS[item.locate], "little")
        enq_time = launch_time = identity = None
        result = reason = 0
        if staged:
            attempt_time, tx_pending = attempts[key]
            assert t3 <= attempt_time < released
            if first_fault is not None and attempt_time >= first_fault:
                reason = 2
            elif tx_pending == 8 and attempt_time not in launch_ticks:
                reason = 1
            else:
                result = 1
            observed_attempts.append((item.seq, item.epoch, result, reason))
            if result:
                successful += 1
                enq_time, identity = enqueue[key]
                assert enq_time == attempt_time and identity == successful
                wanted_enqueues.append(key)
            else:
                rejected += 1
        if key in launched_by_key:
            ticket, launch_time = launched_by_key[key]
            assert enq_time is not None and launch_time >= enq_time
            assert first_fault is None or launch_time < first_fault
            assert ticket == Ticket(identity, item.seq, item.epoch, symbol, t0, 0, price, staged)
        actual = struct.unpack_from("<13I", image, symbols["replay_records"] + 52 * index)
        assert (joined(*actual[:2]), joined(*actual[2:4]), joined(*actual[4:6]), *actual[6:]) == (
            item.seq, t0, symbol, (item.locate << 16) | ord("A"), side, shares, price, staged, result, reason,
        )
        rows.append(dict(
            mode=mode, shape=shape, period=period, seed=seed, epoch=item.epoch, sequence=f"0x{item.seq:016x}",
            tag=tag, ticket_id=identity, t0=t0-origin, t1=t1-origin, t2=t2-origin, handler_start=start-origin,
            t3=t3-origin, t4=None if enq_time is None else enq_time-origin,
            t5=None if launch_time is None else launch_time-origin, release=released-origin,
            send_attempted=int(bool(staged)), disposition=reason, staged_quantity=staged,
            validation=t1-t0, queue_wait=t2-t1, dispatch=start-t2, handler=t3-start,
            handler_instructions=last_order-initial_order+1, context_to_release=released-t2,
            strategy_to_enqueue=None if enq_time is None else enq_time-t3,
            enqueue_to_egress=None if launch_time is None else launch_time-enq_time,
            receive_to_egress=None if launch_time is None else launch_time-t0,
        ))
    assert observed_attempts == send_results and len(attempts) == len(send_results)
    assert list(enqueue) == wanted_enqueues and (successful, rejected) == (final["send_successes"], final["send_rejections"])
    assert set(launched_by_key) <= set(wanted_enqueues)
    assert [entry[0] for entry in launches] == sorted(entry[0] for entry in launches)
    assert struct.unpack_from("<I", image, symbols["replay_messages"]) == (len(items),)
    totals = struct.unpack_from("<35I", image, symbols["replay_results"])
    assert totals[:4] == (fault, 2 if fault else 1, 4 if fault else 0, len(items))
    assert joined(*totals[29:31]) == snapshot_transmissions[0]
    offered = [item for group in dataset.groups for item in group]
    eligible = sum(fields(dataset, item)[-1] != 0 for item in offered)
    lost = count - accepted
    observed = sum(origin <= tick < origin + window for _, tick in launched_by_key.values())
    lossless = fault == lost == rejected == 0 and len(launches) == eligible
    if fault == rejected == 0:
        assert lossless, "healthy, drained replay lost eligible tickets"
    final["time"] -= origin
    final["next_sequence"] = f"0x{final['next_sequence']:016x}"
    return dict(mode=mode, shape=shape, period=period, seed=seed, frames=count, dataset_sha256=dataset.digest,
                window=window, offered_relevant=len(offered), eligible=eligible, lost_frames=lost,
                post_capture_drops=final["captured_frames"] - accepted - final["end_sessions"],
                descriptor_overflows=final["rx_overflows"] - final["capture_overflows"],
                first_fault_tick=None if first_fault is None else first_fault-origin,
                published=final["admitted_messages"], aborted_before_launch=successful-final["tx_packets"],
                window_launches=observed, lossless=int(lossless), **final), rows


def distribution(values):
    if not values:
        return dict(samples=0, minimum="", p50="", p99="", maximum="")
    ordered = sorted(values)
    n = len(ordered)
    return dict(samples=n, minimum=ordered[0], p50=ordered[(n + 1)//2 - 1],
                p99=ordered[(99*n + 99)//100 - 1], maximum=ordered[-1])


def csv_write(path, rows, fieldnames=None):
    with path.open("w", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=fieldnames or list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)


def report(directory, trials, messages, metadata):
    groups = defaultdict(list)
    observations = defaultdict(list)
    for run in trials:
        groups[run["shape"], run["mode"], run["period"]].append(run)
    for row in messages:
        observations[row["shape"], row["mode"], row["period"]].append(row)
    summaries = []
    table = []
    envelopes = {}
    for (shape, mode, period), runs in groups.items():
        for metric in METRICS:
            sample = [row[metric] for row in observations[shape, mode, period] if row[metric] is not None]
            summaries.append(dict(shape=shape, mode=mode, period=period, metric=metric, **distribution(sample)))
        tx = summaries[-1]
        max_rx = max(run["rx_high_water"] for run in runs)
        max_tx = max(run["tx_high_water"] for run in runs)
        drops = sum(run["lost_frames"] for run in runs)
        rejects = sum(run["send_rejections"] for run in runs)
        offers = sum(run["offered_relevant"] for run in runs)
        interval = sum(run["window"] for run in runs)
        offered_rate = 1_000_000 * offers / interval
        launched_rate = 1_000_000 * sum(run["window_launches"] for run in runs) / interval
        previous = envelopes.get((shape, mode))
        if all(run["lossless"] for run in runs) and (previous is None or period < previous[0]):
            envelopes[shape, mode] = (period, offered_rate)
        table.append(f"| {shape} | {mode} | {period} | {offered_rate:.1f} | {launched_rate:.1f} | "
                     f"{max_rx} / {max_tx} | {drops} | {rejects} | {tx['samples']} / {tx['p50']} / {tx['p99']} |")
    csv_write(directory / "trials.csv", trials)
    csv_write(directory / "messages.csv", messages, MESSAGE_FIELDS)
    csv_write(directory / "distributions.csv", summaries)
    lines = [
        "# NettSend G3 replay sweep", "", *[f"- {line}" for line in metadata], "",
        "The source starts on arm and follows absolute SOP offsets through the full offered window.",
        "Shutdown and drain are outside the offered-rate window. Drops and rejections sum across seeds.",
        "Queue peaks are the maximum across seeds. Latencies pool samples and use nearest-rank percentiles.",
        "Times are simulated clock cycles from the first accepted data frame.", "", "## Fastest lossless tested points", "",
    ]
    lines += [f"- {shape} {mode} at {period} cycles/frame, {rate:.1f} relevant messages per million cycles."
              for (shape, mode), (period, rate) in envelopes.items()]
    lines += [
        "", "A point is lossless when every frame is accepted, every eligible ticket launches, and all seeds "
        "complete without receive faults or SEND rejections.", "",
        "| Pattern | Access | Cycles/frame | Relevant offers / Mcycle | Ticket launches / Mcycle | RX/TX peaks | Lost frames | SEND rejections | SOP latency n / p50 / p99 |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |", *table, "",
        "The CSVs include each run's counters, every descriptor's stage events, and per-stage min, p50, p99, "
        "max, and sample counts. Blank latency cells represent a stage with no observations.", "",
    ]
    (directory / "report.md").write_text("\n".join(lines))


def tool_version(command):
    return subprocess.check_output([command, "--version"], text=True).splitlines()[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--nm", required=True)
    parser.add_argument("--cc", default="clang")
    parser.add_argument("--verilator", default="verilator")
    parser.add_argument("--frames", type=int, default=192)
    parser.add_argument("--seeds", type=int, nargs="+", default=[2, 5, 9])
    parser.add_argument("--periods", type=int, nargs="+")
    parser.add_argument("--smoke", action="store_true")
    args = parser.parse_args()
    directory = OUT / ("smoke" if args.smoke else "sweep")
    count, seeds = (12, [2]) if args.smoke else (args.frames, args.seeds)
    points = (("steady", 1200), ("steady", 48)) if args.smoke else (
        [("steady", p) for p in sorted(set(args.periods or STEADY), reverse=True)] +
        ([] if args.periods else [("paired", p) for p in PAIRED])
    )
    assert count > 0 and (args.periods or args.smoke or count % 2 == 0)
    builds = {mode: elf(mode, args.nm, OUT) for mode in ("load", "custom")}
    sets = {seed: corpus(seed, count) for seed in seeds}
    assert all(sum(map(len, dataset.groups)) <= 384 for dataset in sets.values()), "fixture exceeds replay records"
    trials, messages = [], []
    for shape, period in points:
        for seed, dataset in sets.items():
            for mode, build in builds.items():
                case = directory / f"{shape}_{period}" / str(seed) / mode
                trial, rows = verify(case, mode, build, dataset, shape, period, seed)
                trials.append(trial)
                messages.extend(rows)
                print(f"PASS replay {shape} period={period} seed={seed} mode={mode} "
                      f"admitted={trial['published']} packets={trial['tx_packets']} lost_frames={trial['lost_frames']}", flush=True)
    if not args.periods:
        for mode in builds:
            assert any(run["lossless"] for run in trials if run["mode"] == mode)
            assert any(run["lost_frames"] for run in trials if run["mode"] == mode)
    revision = subprocess.check_output(["git", "rev-parse", "--short", "HEAD"], cwd=ROOT, text=True).strip()
    metadata = [f"Base revision `{revision}` plus working tree changes.",
                f"{count} runtime data frames per trial. Seeds {', '.join(map(str, seeds))}.",
                f"16-byte RX and TX beats, one TX ready tick per eight cycles, {PAIR_GAP}-cycle spacing inside pairs.",
                tool_version(args.verilator), tool_version(args.cc), f"Python {platform.python_version()}"]
    report(directory, trials, messages, metadata)
    print(f"PASS replay sweep: {len(trials)} trials, {len(messages)} measured messages, {directory / 'report.md'}")


if __name__ == "__main__":
    main()
