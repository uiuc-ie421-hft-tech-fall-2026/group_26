#!/usr/bin/env python3
"""Send the two-ticket fixture and verify FPGA replies on a Linux Ethernet interface."""

import argparse
from dataclasses import replace
from pathlib import Path
import socket
import sys
from tempfile import TemporaryDirectory
from time import monotonic

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "u55c"))
from smoke import ALPHA, FIRST, ORDERS, prepare
from tx_frame_oracle import LAB, Ticket, verify_frame


def parse_mac(text):
    try:
        mac = bytes.fromhex(text.replace(":", ""))
    except ValueError as error:
        raise argparse.ArgumentTypeError("expected a six-byte MAC address") from error
    if len(mac) != 6 or not any(mac) or mac[0] & 1:
        raise argparse.ArgumentTypeError("expected a unicast MAC address")
    return mac


def replay(link, fpga_mac, peer_mac):
    with TemporaryDirectory(prefix="nettsend-cmac-") as staging:
        fixtures = Path(staging)
        prepare(fixtures)
        orders = (fixtures / "orders.bin").read_bytes()
        end = (fixtures / "end.bin").read_bytes()

    network = replace(LAB, source_mac=fpga_mac, destination_mac=peer_mac)
    reply_prefix = peer_mac + fpga_mac + b"\x08\x00"
    link.send(orders[:6] + peer_mac + orders[12:])
    deadline = monotonic() + 5
    first_ingress = None
    for index, (shares, price) in enumerate(ORDERS, start=1):
        while True:
            remaining = deadline - monotonic()
            if remaining <= 0:
                raise TimeoutError(f"timed out waiting for ticket {index}")
            link.settimeout(remaining)
            raw = link.recv(2048)
            if raw.startswith(reply_prefix) and raw[42:46] == b"NTSD":
                break

        ingress = int.from_bytes(raw[-8:], "big")
        if first_ingress is None:
            first_ingress = ingress
        if ingress != first_ingress:
            raise ValueError("the two tickets have different ingress timestamps")
        ticket = Ticket(index, FIRST + index - 1, 1, ALPHA, ingress, 0, price, min(shares, 150))
        verify_frame(raw, ticket, network)
        print(f"Verified ticket {index}, sequence {ticket.sequence}, price {price}, quantity {ticket.quantity}")

    link.send(end[:6] + peer_mac + end[12:])
    print("Sent end-of-session packet")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("interface", help="hft05 Ethernet interface cabled to the U55C")
    parser.add_argument("fpga_mac", type=parse_mac, help="CMAC_SOURCE_MAC used for the image")
    args = parser.parse_args()
    try:
        # ETH_P_ALL so the socket can capture raw IPv4 replies without routing them.
        with socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.htons(3)) as link:
            link.bind((args.interface, 3))
            peer_mac = link.getsockname()[4]
            replay(link, args.fpga_mac, peer_mac)
    except (AttributeError, OSError, ValueError, AssertionError) as error:
        parser.exit(1, f"CMAC wire replay failed: {error}\n")


if __name__ == "__main__":
    main()
