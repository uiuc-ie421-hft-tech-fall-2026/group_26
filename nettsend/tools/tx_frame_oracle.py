"""Independent wire-format and checksum checks for the v1 ticket stream."""

from dataclasses import dataclass
from struct import pack, unpack

from test_rx_feed import checksum


@dataclass(frozen=True)
class Network:
    source_mac: bytes
    destination_mac: bytes
    source_ip: bytes
    destination_ip: bytes
    source_port: int
    destination_port: int
    ttl: int


LAB = Network(bytes.fromhex("020000000001"), bytes.fromhex("020000000002"),
              bytes.fromhex("c0000201"), bytes.fromhex("c0000202"), 18000, 18001, 64)
ALTERNATE = Network(bytes.fromhex("02ab012345de"), bytes.fromhex("06ff1020ee76"),
                    bytes.fromhex("c63364fa"), bytes.fromhex("cb0071c7"), 65530, 32769, 31)


@dataclass(frozen=True)
class Ticket:
    ticket_id: int
    sequence: int
    epoch: int
    symbol: int
    ingress: int
    side: int
    price: int
    quantity: int

    def payload(self):
        return pack("!4sHHI4xQQ8sIIQ", b"NTSD", 1, self.side, self.epoch, self.sequence, self.ticket_id,
                    self.symbol.to_bytes(8, "little"), self.price, self.quantity, self.ingress)


def udp_pseudo_header(network, length):
    return pack("!4s4sBBH", network.source_ip, network.destination_ip, 0, 17, length)


def checksum_with_zero_field(ticket, network):
    payload = ticket.payload()
    length = 8 + len(payload)
    header = pack("!4H", network.source_port, network.destination_port, length, 0)
    return checksum(udp_pseudo_header(network, length) + header + payload)


def expected_frame(ticket, network):
    payload = ticket.payload()
    udp_length = 8 + len(payload)
    udp = pack("!4H", network.source_port, network.destination_port, udp_length,
               checksum_with_zero_field(ticket, network) or 0xFFFF)
    ip = pack("!BBHHHBBH4s4s", 0x45, 0, 20 + udp_length, 0, 0x4000, network.ttl, 17, 0,
              network.source_ip, network.destination_ip)
    ip = ip[:10] + pack("!H", checksum(ip)) + ip[12:]
    return network.destination_mac + network.source_mac + b"\x08\x00" + ip + udp + payload


def verify_frame(raw, ticket, network=LAB):
    if len(raw) != 98 or raw[:14] != network.destination_mac + network.source_mac + b"\x08\x00":
        raise AssertionError("wrong Ethernet addresses, type, or frame length")
    ip, udp = raw[14:34], raw[34:]
    ip_length = unpack("!H", ip[2:4])[0]
    source, destination, udp_length, udp_checksum = unpack("!4H", udp[:8])
    if ip[0] != 0x45 or ip[9] != 17 or ip_length != len(raw) - 14 or checksum(ip):
        raise AssertionError("invalid IPv4 envelope or checksum")
    if (source, destination) != (network.source_port, network.destination_port) or udp_length != len(udp):
        raise AssertionError("wrong UDP ports or length")
    if udp_checksum == 0 or checksum(udp_pseudo_header(network, udp_length) + udp):
        raise AssertionError("invalid UDP checksum")
    if raw != expected_frame(ticket, network):
        raise AssertionError(f"wire data differs for ticket {ticket.ticket_id:#x}: {raw.hex()}")
