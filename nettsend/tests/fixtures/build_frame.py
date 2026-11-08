#!/usr/bin/env python3
"""Build the shared Ethernet/IPv4/UDP ITCH-like fixture sequence.

Source of truth for offsets, frames.bin (u16 LE length + bytes), legacy
add_order.*, and sw/frame_data.h. Message types: A=add, D=delete.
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


def build_frame(msg_type: int, side: int, price: int, qty: int) -> bytes:
    if msg_type == MSG_ADD:
        payload = struct.pack(">BBII", msg_type, side, price, qty)
    else:
        payload = struct.pack(">BBI", msg_type, side, price) + b"\x00\x00\x00\x00"
        # Keep payload 10 bytes so frame length stays 52 like add
        payload = struct.pack(">BBII", msg_type, side, price, 0)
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


def write_frames_bin(frames: list[bytes]) -> None:
    blob = bytearray()
    for fr in frames:
        blob += struct.pack("<H", len(fr))
        blob += fr
    (FIXTURE / "frames.bin").write_bytes(blob)


def write_legacy(frame: bytes) -> None:
    (FIXTURE / "add_order.bin").write_bytes(frame)
    hex_lines = "\n".join(f"{byte:02x}" for byte in frame) + "\n"
    (FIXTURE / "add_order.hex").write_text(hex_lines)


def write_header(frames: list[bytes], best_bid: int, best_ask: int) -> None:
    frame_len = len(frames[0])
    first_body = ", ".join(f"0x{b:02x}" for b in frames[0])
    rows = []
    for i, fr in enumerate(frames):
        body = ", ".join(f"0x{b:02x}" for b in fr)
        rows.append(f"    {{ /* frame {i} */ {body} }}")
    flat_body = ",\n".join(rows)

    text = f"""#ifndef FRAME_DATA_H
#define FRAME_DATA_H

#include <stdint.h>

#define FRAME_LEN {frame_len}
#define FRAME_COUNT {len(frames)}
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

/* Legacy single-frame alias (first message). */
static const uint8_t frame_bytes[FRAME_LEN] = {{
    {first_body}
}};

static const uint8_t all_frame_bytes[FRAME_COUNT][FRAME_LEN] = {{
{flat_body}
}};

#endif
"""
    HEADER.write_text(text)


def main() -> None:
    frames = build_sequence()
    for fr in frames:
        check_frame(fr)
    best_bid, best_ask = simulate_book(frames)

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
        if f"#define EXPECT_BEST_BID {best_bid}" not in header:
            raise SystemExit("frame_data.h EXPECT_BEST_BID mismatch")
        print(
            f"fixture ok: {len(frames)} frames, best_bid {best_bid}, best_ask {best_ask}"
        )
        return

    write_legacy(frames[0])
    write_frames_bin(frames)
    write_header(frames, best_bid, best_ask)
    print(
        f"wrote {len(frames)} frames ({len(frames[0])} bytes each); "
        f"best_bid={best_bid} best_ask={best_ask}"
    )


if __name__ == "__main__":
    main()
