#!/usr/bin/env python3
"""Select real ITCH sell orders and write a capture for the existing CMAC demo."""

from argparse import ArgumentParser
from pathlib import Path
import struct
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from test_rx_feed import SYMBOLS, ethernet, mold
from test_rx_system import FIRST
from wire_replay import parse_mac

DEMO_LOCATE = next(locate for locate, symbol in SYMBOLS.items() if symbol.rstrip() == b"ALPHA")
END_OF_SESSION = 0xFFFF
PCAP_MAGIC = {
    b"\xd4\xc3\xb2\xa1": "<",
    b"\xa1\xb2\xc3\xd4": ">",
    b"\x4d\x3c\xb2\xa1": "<",
    b"\xa1\xb2\x3c\x4d": ">",
}


def ethernet_frames(stream):
    header = stream.read(24)
    endian = PCAP_MAGIC.get(header[:4])
    if len(header) != 24 or endian is None:
        raise ValueError("expected a classic PCAP capture")
    if struct.unpack_from(endian + "I", header, 20)[0] & 0xFFFF != 1:
        raise ValueError("expected Ethernet link type")
    while record := stream.read(16):
        if len(record) != 16:
            raise ValueError("truncated PCAP record")
        _, _, size, _ = struct.unpack(endian + "IIII", record)
        if size > 1_048_576:
            raise ValueError("PCAP record exceeds maximum supported size")
        frame = stream.read(size)
        if len(frame) != size:
            raise ValueError("truncated Ethernet frame")
        yield frame


def itch_messages(frame):
    ip_offset = 18 if frame[12:14] == b"\x81\x00" else 14
    if frame[ip_offset - 2:ip_offset] != b"\x08\x00":
        return
    ip = frame[ip_offset:]
    if len(ip) < 28 or ip[0] != 0x45 or ip[9] != 17:
        return
    ip_length = int.from_bytes(ip[2:4], "big")
    fragment = int.from_bytes(ip[6:8], "big")
    if fragment & 0x3FFF or not 28 <= ip_length <= len(ip):
        return
    udp_length = int.from_bytes(ip[24:26], "big")
    if not 28 <= udp_length <= ip_length - 20:
        return
    payload = ip[28:20 + udp_length]
    count = int.from_bytes(payload[18:20], "big")
    if not 0 < count <= (len(payload) - 20) // 3:
        return
    offset = 20
    messages = []
    for _ in range(count):
        length = int.from_bytes(payload[offset:offset + 2], "big")
        offset += 2
        if length == 0 or offset + length > len(payload):
            return
        messages.append(payload[offset:offset + length])
        offset += length
    if offset == len(payload):
        yield from messages


class InsufficientOrders(ValueError):
    """The capture ended before two eligible orders were found."""


def choose_orders(stream):
    orders = []
    for frame in ethernet_frames(stream):
        for message in itch_messages(frame):
            if len(message) != 36 or message[0:1] != b"A" or message[19:20] != b"S":
                continue
            shares = int.from_bytes(message[20:24], "big")
            price = int.from_bytes(message[32:36], "big")
            if shares >= 100 and 0 < price <= 105000:
                orders.append(message)
                if len(orders) == 2:
                    return orders
    raise InsufficientOrders("capture had fewer than two compatible sell Add Orders")


def read_orders(path):
    if path.suffix != ".zst":
        with path.open("rb") as stream:
            return choose_orders(stream)
    with subprocess.Popen(["zstd", "-dc", "--", str(path)], stdout=subprocess.PIPE) as reader:
        try:
            orders = choose_orders(reader.stdout)
        except InsufficientOrders as error:
            if reader.wait():
                raise ValueError("zstd failed to decompress the capture") from error
            raise
        finally:
            if reader.poll() is None:
                reader.terminate()
    return orders


def write_replay(path, orders, peer_mac):
    locate = DEMO_LOCATE.to_bytes(2, "big")
    remapped = [order[:1] + locate + order[3:] for order in orders]
    frames = (
        ethernet(mold(FIRST, remapped)),
        ethernet(mold(FIRST + len(orders), count=END_OF_SESSION)),
    )
    with path.open("xb") as packet_file:
        packet_file.write(struct.pack("<IHHIIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1))
        for index, frame in enumerate(frames):
            packet_file.write(struct.pack("<IIII", 1700000000 + index, 0, len(frame), len(frame)))
            packet_file.write(frame[:6] + peer_mac + frame[12:])


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path, help="original Nasdaq PCAP or .pcap.zst")
    parser.add_argument("output", type=Path, help="new lab replay PCAP")
    parser.add_argument("--peer-mac", required=True, type=parse_mac,
                        help="MAC address of the NIC cabled to the FPGA")
    args = parser.parse_args()
    if args.input.resolve() == args.output.resolve() or args.output.exists():
        parser.error("choose a new output file")
    try:
        orders = read_orders(args.input)
        write_replay(args.output, orders, args.peer_mac)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    for order in orders:
        stock = order[24:32].decode("ascii", errors="replace").strip()
        shares = int.from_bytes(order[20:24], "big")
        price = int.from_bytes(order[32:36], "big")
        print(f"{stock}: {shares} shares at USD {price // 10000}.{price % 10000:04d}, "
              f"expected ALPHA buy ticket for {min(shares, 150)} shares")
    print(f"Wrote {args.output}. Both stock locates were mapped to the FPGA's ALPHA demo slot.")


if __name__ == "__main__":
    main()
