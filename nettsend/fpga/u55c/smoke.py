#!/usr/bin/env python3
"""Prepare a two-ticket replay or check captured TX against the wire oracle."""

import argparse
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from test_rx_feed import add, ethernet, frame, mold
from test_rx_system import FIRST
from tx_frame_oracle import Ticket, verify_frame


ORDERS = ((131, 104400), (313, 104900))
ALPHA = int.from_bytes(b"ALPHA   ", "little")


def prepare(directory):
    directory.mkdir(parents=True, exist_ok=True)
    (directory / "orders.bin").write_bytes(frame(
        FIRST, [add(12, b"S", shares=quantity, price=price) for quantity, price in ORDERS]))
    (directory / "end.bin").write_bytes(ethernet(mold(FIRST + len(ORDERS), count=0xFFFF)))


def check(directory):
    captures = (directory / "tickets.txt").read_text().splitlines()
    if len(captures) != len(ORDERS):
        raise ValueError(f"expected {len(ORDERS)} tickets, got {len(captures)}")
    first_ingress = None
    first_latency = None
    previous_launch = -1
    for index, (line, (shares, price)) in enumerate(zip(captures, ORDERS)):
        launch, ingress, packet = line.split()
        launch, ingress = int(launch), int(ingress)
        if first_ingress is None:
            first_ingress = ingress
        if ingress != first_ingress or launch <= max(ingress, previous_launch):
            raise ValueError("invalid ticket timestamps")
        ticket = Ticket(index + 1, FIRST + index, 1, ALPHA, ingress, 0, price, min(shares, 150))
        verify_frame(bytes.fromhex(packet), ticket)
        previous_launch = launch
        if index == 0:
            first_latency = launch - ingress
            print(f"PASS ticket 1: RX SOP to TX SOP = {first_latency} cycles")
        else:
            print(f"PASS ticket {index + 1}: frame verified under TX backpressure")
    return first_latency


def compare(ordinary, custom, baseline):
    for fixture in ("orders.bin", "end.bin"):
        if (ordinary / fixture).read_bytes() != (custom / fixture).read_bytes():
            raise ValueError(f"replay inputs differ: {fixture}")
    print("Historical RV32I software" if baseline == "legacy" else "NettSend with ordinary loads")
    ordinary_cycles = check(ordinary)
    print("NettSend with custom packet reads")
    custom_cycles = check(custom)
    print(f"First-ticket speedup at the same clock: {ordinary_cycles / custom_cycles:.3f}x")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--simulate", action="store_true")
    mode.add_argument("--check", action="store_true")
    mode.add_argument("--compare-custom", type=Path, metavar="CUSTOM_DIR",
                      help="compare a baseline directory with CUSTOM_DIR")
    parser.add_argument("--baseline", choices=("load", "legacy"), default="load",
                        help="label the baseline used with --compare-custom")
    args = parser.parse_args()
    directory = args.directory.resolve()
    if args.compare_custom:
        compare(directory, args.compare_custom.resolve(), args.baseline)
        return
    if not args.check:
        prepare(directory)
    if args.simulate:
        subprocess.run([str(directory / "sim/Vtb_nettsend_u55c")], cwd=directory, check=True)
    if args.simulate or args.check:
        check(directory)


if __name__ == "__main__":
    main()
