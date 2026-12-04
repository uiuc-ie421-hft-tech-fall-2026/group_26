#!/usr/bin/env python3
"""Exercise launch cancellation and compare every complete packet with a wire oracle."""

import argparse
from dataclasses import astuple, replace
from pathlib import Path
import random
import subprocess

from tx_frame_oracle import ALTERNATE, LAB, Ticket, checksum_with_zero_field, verify_frame


def replay(seed, width, network):
    rng = random.Random(seed)
    modes = [0, 1, 2, 5]
    if width < 98:
        modes.extend([3, 4, 6])
    modes.extend([0] * 32)
    plan = []
    for n, mode in enumerate(modes):
        symbol = rng.choice([b"ALPHA   ", b"BETA    ", b"ABCDEFGH", b"Q       "])
        ticket = Ticket(0xFEDCBA98FFFFFFF0 + n, rng.getrandbits(64), rng.getrandbits(32),
                        int.from_bytes(symbol, "little"), rng.getrandbits(64),
                        n % 2, rng.getrandbits(32), rng.getrandbits(32))
        if n == 0:
            # Set the final checksum word to the complement of the other words.
            ticket = replace(ticket, ingress=ticket.ingress & ~0xFFFF)
            ticket = replace(ticket, ingress=ticket.ingress | checksum_with_zero_field(ticket, network))
            assert checksum_with_zero_field(ticket, network) == 0
        plan.append((mode, ticket))
    return plan


def verify(wire, plan, network):
    launched = [ticket.ticket_id for mode, ticket in plan if mode not in (1, 2, 5)]
    complete = [ticket for mode, ticket in plan if mode not in (1, 2, 5, 6)]
    launches, packets = [], []
    for kind, ticket_id, value in (line.split() for line in wire.read_text().splitlines()):
        identity = int(ticket_id, 16)
        if kind == "L":
            assert int(value, 16) >= 0xCEF9213BFFFFFFF0
            launches.append(identity)
        elif kind == "T":
            packets.append((identity, bytes.fromhex(value)))
        else:
            raise AssertionError(f"unknown TX evidence row {kind}")
    assert launches == launched, (launches, launched)
    assert [identity for identity, _ in packets] == [ticket.ticket_id for ticket in complete]
    for (_, wire_bytes), ticket in zip(packets, complete, strict=True):
        verify_frame(wire_bytes, ticket, network)
    assert packets[0][1][40:42] == b"\xff\xff", "computed zero checksum was not transmitted as FFFF"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim", required=True, type=Path)
    parser.add_argument("--width", required=True, type=int)
    parser.add_argument("--alternate", action="store_true")
    args = parser.parse_args()
    network = ALTERNATE if args.alternate else LAB
    for seed in (2, 5, 9):
        plan = replay(seed, args.width, network)
        source = args.sim.parent / f"commands_{seed}.txt"
        wire = args.sim.parent / f"wire_{seed}.txt"
        source.write_text("".join(f"{mode} " + " ".join(f"{field:x}" for field in astuple(ticket)) + "\n"
                                  for mode, ticket in plan))
        subprocess.run([str(args.sim.resolve()), f"+FIXTURE={source}", f"+WIRE={wire}", f"+SEED={seed}"],
                       check=True, timeout=30)
        verify(wire, plan, network)
    print(f"PASS TX wire oracle width={args.width} alternate={int(args.alternate)}")


if __name__ == "__main__":
    main()
