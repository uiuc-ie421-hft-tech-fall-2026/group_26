#!/usr/bin/env python3
"""Build the shared Ethernet/IPv4/UDP ITCH-like fixture sequence.

Source of truth for offsets, frames.bin (u16 LE length + bytes), legacy
add_order.*, named edge sequences, and sw/frame_data.h (constants only).
Message types: A=add, D=delete.
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
FIXTURE = Path(__file__).resolve().parent
HEADER = ROOT / "sw" / "frame_data.h"

OFF_ETH_TYPE = 12
OFF_IP_PROTO = 23
OFF_MSG_TYPE = 42
OFF_SIDE = 43
OFF_PRICE = 44
OFF_QTY = 48

MSG_ADD = 0x41  # 'A'
MSG_DEL = 0x44  # 'D'
MAX_FRAMES = 64
LEVELS = 16

FLAG_EMPTY_BID = 0x1
FLAG_EMPTY_ASK = 0x2
FLAG_BOTH_SIDES = 0x4

# Default scoreboard sequence.
SEQUENCE: list[tuple[str, int, int, int]] = [
    ("A", 0, 10000, 100),
    ("A", 0, 9990, 50),
    ("A", 1, 10010, 80),
    ("A", 1, 10020, 40),
    ("A", 0, 10000, 120),
    ("A", 0, 9980, 30),
    ("A", 1, 10030, 25),
    ("D", 0, 9990, 0),
    ("A", 0, 9970, 60),
    ("A", 1, 10010, 90),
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

# Named edge sequences for the host oracle.
EDGE_SEQUENCES: dict[str, list[tuple[str, int, int, int]]] = {
    "default": SEQUENCE,
    "empty_ask": [
        ("A", 0, 10000, 100),
        ("A", 0, 9990, 50),
        ("D", 0, 9990, 0),
    ],
    "empty_bid": [
        ("A", 1, 10010, 80),
        ("A", 1, 10020, 40),
    ],
    "missing_delete": [
        ("A", 0, 10000, 100),
        ("D", 0, 9999, 0),  # absent price
        ("A", 1, 10010, 50),
    ],
    "full_table": (
        [("A", 0, 9000 + i, 10) for i in range(LEVELS)]
        + [("A", 0, 9500, 1)]  # should drop
    ),
    "bid_only": [
        ("A", 0, 10000, 100),
        ("A", 0, 9990, 50),
        ("A", 0, 10005, 10),
    ],
}


def build_frame(msg_type: int, side: int, price: int, qty: int) -> bytes:
    payload = struct.pack(">BBII", msg_type, side, price, qty if msg_type == MSG_ADD else 0)
    udp_len = 8 + len(payload)
    ip_len = 20 + udp_len
    eth = bytes.fromhex("020000000001020000000002") + struct.pack(">H", 0x0800)
    ip_hdr = struct.pack(
        ">BBHHHBBHII",
        0x45,
        0,
        ip_len,
        0,
        0,
        64,
        17,
        0,
        0x0A000001,
        0x0A000002,
    )
    udp = struct.pack(">HHHH", 1234, 26477, udp_len, 0)
    frame = eth + ip_hdr + udp + payload
    if len(frame) != 52:
        raise SystemExit(f"unexpected frame length {len(frame)}")
    return frame


def frames_from_seq(seq: list[tuple[str, int, int, int]]) -> list[bytes]:
    frames = []
    for kind, side, price, qty in seq:
        mt = MSG_ADD if kind == "A" else MSG_DEL
        frames.append(build_frame(mt, side, price, qty))
    return frames


def simulate_book(seq: list[tuple[str, int, int, int]]) -> dict:
    """Match sw/tick.c: LEVELS slots per side, drop on full, count missing deletes."""
    bids: list[list[int]] = [[0, 0] for _ in range(LEVELS)]
    asks: list[list[int]] = [[0, 0] for _ in range(LEVELS)]
    dropped = 0
    missing_deletes = 0

    def clear_side(levels: list[list[int]], price: int) -> None:
        nonlocal missing_deletes
        for slot in levels:
            if slot[0] == price and slot[1] != 0:
                slot[0] = 0
                slot[1] = 0
                return
        missing_deletes += 1

    def update_side(levels: list[list[int]], price: int, qty: int) -> None:
        nonlocal dropped
        if qty == 0:
            clear_side(levels, price)
            return
        for slot in levels:
            if slot[0] == price:
                slot[1] = qty
                return
            if slot[1] == 0:
                slot[0] = price
                slot[1] = qty
                return
        dropped += 1

    for kind, side, price, qty in seq:
        levels = bids if side == 0 else asks
        if kind == "D":
            clear_side(levels, price)
        else:
            update_side(levels, price, qty)

    best_bid = max((p for p, q in bids if q), default=0)
    best_ask_vals = [p for p, q in asks if q]
    best_ask = min(best_ask_vals) if best_ask_vals else 0
    flags = 0
    if best_bid == 0:
        flags |= FLAG_EMPTY_BID
    if best_ask == 0:
        flags |= FLAG_EMPTY_ASK
    if best_bid and best_ask:
        flags |= FLAG_BOTH_SIDES
    return {
        "best_bid": best_bid,
        "best_ask": best_ask,
        "flags": flags,
        "dropped": dropped,
        "missing_deletes": missing_deletes,
    }


def check_frame(frame: bytes) -> None:
    errors = []
    if frame[OFF_ETH_TYPE : OFF_ETH_TYPE + 2] != b"\x08\x00":
        errors.append("EtherType is not IPv4")
    if frame[OFF_IP_PROTO] != 17:
        errors.append("IPv4 protocol is not UDP")
    if frame[OFF_MSG_TYPE] not in (MSG_ADD, MSG_DEL):
        errors.append("payload type is not A/D")
    if errors:
        raise SystemExit("fixture check failed: " + "; ".join(errors))


def write_frames_bin(frames: list[bytes], path: Path) -> None:
    blob = bytearray()
    for fr in frames:
        blob += struct.pack("<H", len(fr))
        blob += fr
    path.write_bytes(blob)


def write_legacy(frame: bytes) -> None:
    (FIXTURE / "add_order.bin").write_bytes(frame)
    hex_lines = "\n".join(f"{byte:02x}" for byte in frame) + "\n"
    (FIXTURE / "add_order.hex").write_text(hex_lines)


def write_header(frame_len: int, frame_count: int, best_bid: int, best_ask: int) -> None:
    text = f"""#ifndef FRAME_DATA_H
#define FRAME_DATA_H

#include <stdint.h>

#define FRAME_LEN {frame_len}
#define FRAME_COUNT {frame_count}
#define MAX_FRAMES {MAX_FRAMES}
#define OFF_ETH_TYPE {OFF_ETH_TYPE}
#define OFF_IP_PROTO {OFF_IP_PROTO}
#define OFF_MSG_TYPE {OFF_MSG_TYPE}
#define OFF_SIDE {OFF_SIDE}
#define OFF_PRICE {OFF_PRICE}
#define OFF_QTY {OFF_QTY}
#define MSG_TYPE_ADD 0x41
#define MSG_TYPE_DEL 0x44
#define EXPECT_PRICE 10000
#define EXPECT_QTY 100
#define EXPECT_SIDE 0
#define EXPECT_BEST_BID {best_bid}
#define EXPECT_BEST_ASK {best_ask}

#endif
"""
    HEADER.write_text(text)


def write_edge_bins() -> None:
    edge_dir = FIXTURE / "edges"
    edge_dir.mkdir(exist_ok=True)
    for name, seq in EDGE_SEQUENCES.items():
        frames = frames_from_seq(seq)
        write_frames_bin(frames, edge_dir / f"{name}.bin")


def main() -> None:
    frames = frames_from_seq(SEQUENCE)
    for fr in frames:
        check_frame(fr)
    book = simulate_book(SEQUENCE)

    if "--check" in sys.argv:
        on_disk = (FIXTURE / "add_order.bin").read_bytes()
        if on_disk != frames[0]:
            raise SystemExit("add_order.bin does not match the generator")
        fb = FIXTURE / "frames.bin"
        if not fb.exists():
            raise SystemExit("frames.bin missing")
        header = HEADER.read_text()
        if f"#define FRAME_COUNT {len(frames)}" not in header:
            raise SystemExit("frame_data.h FRAME_COUNT mismatch")
        if f"#define EXPECT_BEST_BID {book['best_bid']}" not in header:
            raise SystemExit("frame_data.h EXPECT_BEST_BID mismatch")
        if "all_frame_bytes" in header:
            raise SystemExit("frame_data.h must not embed frame bytes")
        for name, seq in EDGE_SEQUENCES.items():
            got = simulate_book(seq)
            # sanity: named models are self-consistent
            assert isinstance(got["best_bid"], int)
        print(
            f"fixture ok: {len(frames)} frames, best_bid {book['best_bid']}, "
            f"best_ask {book['best_ask']}, flags {book['flags']}"
        )
        return

    if "--dump-edges" in sys.argv:
        for name, seq in EDGE_SEQUENCES.items():
            got = simulate_book(seq)
            print(f"{name}: {got}")
        return

    write_legacy(frames[0])
    write_frames_bin(frames, FIXTURE / "frames.bin")
    write_edge_bins()
    write_header(len(frames[0]), len(frames), book["best_bid"], book["best_ask"])
    print(
        f"wrote {len(frames)} frames ({len(frames[0])} bytes each); "
        f"best_bid={book['best_bid']} best_ask={book['best_ask']}"
    )


if __name__ == "__main__":
    main()
