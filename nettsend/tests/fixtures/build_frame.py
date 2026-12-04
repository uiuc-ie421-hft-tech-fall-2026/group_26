#!/usr/bin/env python3
"""Build the shared Ethernet/IPv4/UDP simplified ITCH Add Order fixture.

The byte layout is the contract between the software parser and the
AXI-Stream feeder. Running this script rewrites the binary, the hex image,
and sw/frame_data.h, then checks the offsets.
"""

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

EXPECT_PRICE = 10000
EXPECT_QTY = 100
EXPECT_SIDE = 0
MSG_TYPE = 0x41


def build_frame(msg_type=MSG_TYPE, side=EXPECT_SIDE, price=EXPECT_PRICE, qty=EXPECT_QTY) -> bytes:
    payload = struct.pack(">BBII", msg_type, side, price, qty)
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
    if len(eth) != 14 or len(ip_hdr) != 20 or len(udp) != 8 or len(payload) != 10:
        raise SystemExit("header sizes drifted")
    return frame


def check_frame(frame: bytes) -> None:
    errors = []
    if frame[OFF_ETH_TYPE:OFF_ETH_TYPE + 2] != b"\x08\x00":
        errors.append("EtherType is not IPv4")
    if frame[OFF_IP_PROTO] != 17:
        errors.append("IPv4 protocol is not UDP")
    if frame[OFF_MSG_TYPE] != MSG_TYPE:
        errors.append("payload type is not Add Order")
    if frame[OFF_SIDE] != EXPECT_SIDE:
        errors.append("side byte mismatch")
    price = struct.unpack(">I", frame[OFF_PRICE:OFF_PRICE + 4])[0]
    qty = struct.unpack(">I", frame[OFF_QTY:OFF_QTY + 4])[0]
    if price != EXPECT_PRICE:
        errors.append(f"price {price} != {EXPECT_PRICE}")
    if qty != EXPECT_QTY:
        errors.append(f"quantity {qty} != {EXPECT_QTY}")
    if errors:
        raise SystemExit("fixture check failed: " + "; ".join(errors))


def write_header(frame: bytes) -> None:
    body = ", ".join(f"0x{byte:02x}" for byte in frame)
    text = f"""#ifndef FRAME_DATA_H
#define FRAME_DATA_H

#include <stdint.h>

#define FRAME_LEN {len(frame)}
#define OFF_ETH_TYPE {OFF_ETH_TYPE}
#define OFF_IP_PROTO {OFF_IP_PROTO}
#define OFF_MSG_TYPE {OFF_MSG_TYPE}
#define OFF_SIDE {OFF_SIDE}
#define OFF_PRICE {OFF_PRICE}
#define OFF_QTY {OFF_QTY}
#define EXPECT_PRICE {EXPECT_PRICE}
#define EXPECT_QTY {EXPECT_QTY}
#define EXPECT_SIDE {EXPECT_SIDE}

static const uint8_t frame_bytes[FRAME_LEN] = {{
    {body}
}};

#endif
"""
    HEADER.write_text(text)


def write_bin(frame: bytes) -> None:
    (FIXTURE / "add_order.bin").write_bytes(frame)
    hex_lines = "\n".join(f"{byte:02x}" for byte in frame) + "\n"
    (FIXTURE / "add_order.hex").write_text(hex_lines)


def main() -> None:
    frame = build_frame()
    check_frame(frame)
    if "--check" in sys.argv:
        on_disk = (FIXTURE / "add_order.bin").read_bytes()
        if on_disk != frame:
            raise SystemExit("add_order.bin does not match the generator")
        header = HEADER.read_text()
        if f"#define OFF_PRICE {OFF_PRICE}" not in header:
            raise SystemExit("frame_data.h is missing OFF_PRICE")
        if f"#define EXPECT_PRICE {EXPECT_PRICE}" not in header:
            raise SystemExit("frame_data.h is missing EXPECT_PRICE")
        print(f"fixture ok: {len(frame)} bytes, price {EXPECT_PRICE}, qty {EXPECT_QTY}")
        return
    write_bin(frame)
    write_header(frame)
    print(f"wrote {len(frame)}-byte frame")


if __name__ == "__main__":
    main()
