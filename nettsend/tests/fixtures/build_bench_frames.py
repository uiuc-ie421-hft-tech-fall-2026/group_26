#!/usr/bin/env python3
"""Build the 32-frame cached benchmark fixture and optional C header."""

from __future__ import annotations

import argparse
import struct
from pathlib import Path

from build_frame import OFF_MSG_TYPE, OFF_SIDE, OFF_PRICE, OFF_QTY, build_frame

FRAMES = Path(__file__).with_name("frames.bin")
MSG_ADD = ord("A")
MSG_DEL = ord("D")

# (type, side, price, qty) — qty ignored for delete
SEQUENCE: list[tuple[str, int, int, int]] = [
    ("A", 0, 10000, 100),
    ("A", 0, 9990, 50),
    ("A", 1, 10010, 80),
    ("A", 1, 10020, 40),
    ("A", 0, 10000, 120),  # update existing bid
    ("A", 0, 9980, 30),
    ("A", 1, 10030, 25),
    ("D", 0, 9990, 0),
    ("A", 0, 9970, 60),
    ("A", 1, 10010, 90),  # update ask
    ("A", 0, 10005, 10),
    ("D", 1, 10020, 0),
    ("A", 1, 10015, 70),
    ("A", 0, 9960, 20),
    ("A", 0, 10000, 150),
    ("A", 1, 10040, 15),
    ("D", 0, 9980, 0),
    ("A", 0, 9950, 45),
    ("A", 1, 10050, 35),
    ("A", 0, 10000, 200),
    ("D", 1, 10030, 0),
    ("A", 1, 10025, 55),
    ("A", 0, 9940, 12),
    ("A", 0, 10005, 25),
    ("D", 0, 9970, 0),
    ("A", 1, 10010, 100),
    ("A", 0, 10000, 180),
    ("A", 1, 10060, 8),
    ("D", 0, 9960, 0),
    ("A", 0, 9995, 33),
    ("A", 1, 10012, 44),
    ("A", 0, 10000, 220),
]


def build_sequence() -> list[bytes]:
    frames = []
    for kind, side, price, qty in SEQUENCE:
        mt = MSG_ADD if kind == "A" else MSG_DEL
        frames.append(build_frame(mt, side, price, qty))
    return frames


def simulate_book(frames: list[bytes]) -> tuple[int, int]:
    bids: dict[int, int] = {}
    asks: dict[int, int] = {}
    for fr in frames:
        mt = fr[OFF_MSG_TYPE]
        side = fr[OFF_SIDE]
        price = struct.unpack(">I", fr[OFF_PRICE : OFF_PRICE + 4])[0]
        qty = struct.unpack(">I", fr[OFF_QTY : OFF_QTY + 4])[0]
        book = bids if side == 0 else asks
        if mt == MSG_ADD:
            book[price] = qty
        elif mt == MSG_DEL:
            book.pop(price, None)
    best_bid = max((p for p, q in bids.items() if q), default=0)
    best_ask = min((p for p, q in asks.items() if q), default=0)
    return best_bid, best_ask


def write_header(path: Path, frames: list[bytes], best_bid: int, best_ask: int) -> None:
    rows = []
    for frame in frames:
        body = ", ".join(f"0x{byte:02x}" for byte in frame)
        rows.append(f"    {{ {body} }}")
    frame_rows = ",\n".join(rows)

    path.write_text(f"""#ifndef BENCH_FRAMES_H
#define BENCH_FRAMES_H

#include <stdint.h>

#define FRAME_COUNT {len(frames)}u
#define MSG_TYPE_DEL {MSG_DEL}u
#define EXPECT_BEST_BID {best_bid}u
#define EXPECT_BEST_ASK {best_ask}u

static const uint8_t all_frame_bytes[FRAME_COUNT][{len(frames[0])}] = {{
{frame_rows}
}};

#endif
""")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify checked-in frames.bin")
    parser.add_argument("--header", type=Path, help="write the benchmark C fixture header")
    args = parser.parse_args()

    frames = build_sequence()
    blob = b"".join(struct.pack("<H", len(frame)) + frame for frame in frames)
    if args.check:
        if FRAMES.read_bytes() != blob:
            raise SystemExit("frames.bin does not match the benchmark generator")
    else:
        FRAMES.write_bytes(blob)

    best_bid, best_ask = simulate_book(frames)
    if args.header:
        write_header(args.header, frames, best_bid, best_ask)
    print(f"benchmark fixture: {len(frames)} frames, best_bid {best_bid}, best_ask {best_ask}")


if __name__ == "__main__":
    main()
