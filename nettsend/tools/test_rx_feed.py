#!/usr/bin/env python3
"""Generate Ethernet/IPv4/UDP/MoldUDP64 replay and check RTL against an oracle."""

import argparse
from dataclasses import dataclass
from pathlib import Path
import random
import struct
import subprocess


SRC = bytes.fromhex("c000020a")
DST = bytes.fromhex("ef010203")
PORTS = (16000, 17000)
SESSION = b"NETTSEND01"
ALT_SESSION = b"NETTSEND02"
SYMBOLS = {12: b"ALPHA   ", 500: b"BETA    "}
MAX_SEQ = (1 << 64) - 1
MAC, CHECKSUM, LENGTH, GAP, OVERLAP, OVERFLOW, SESSION_FAULT, EXHAUSTED = (
    1 << i for i in range(8)
)
COUNTERS = (
    "accepted_frames", "messages_admitted", "messages_filtered", "unsupported_frames",
    "foreign_frames", "duplicates", "heartbeats", "end_sessions", "malformed",
    "checksums", "gaps", "overlaps", "session_faults", "overflow", "invalid_frames",
)
FAULT_COUNTERS = {
    CHECKSUM: "checksums", LENGTH: "malformed", GAP: "gaps", OVERLAP: "overlaps",
    OVERFLOW: "overflow", SESSION_FAULT: "session_faults",
}


def checksum(data):
    padded = data + b"\0" * (len(data) % 2)
    total = sum(struct.unpack(f"!{len(padded) // 2}H", padded))
    while total >> 16:
        total = (total & 0xFFFF) + (total >> 16)
    return total ^ 0xFFFF


def add(locate, side=b"B", shares=120, price=104321):
    return struct.pack("!cHH6sQcI8sI", b"A", locate, 7, b"\0" * 6, 99, side, shares, b"PAYLOAD ", price)


def delete(locate=12):
    return struct.pack("!cHH6sQ", b"D", locate, 7, b"\0" * 6, 99)


def mold(seq, messages=(), *, session=SESSION, count=None, tail=b""):
    return (struct.pack("!10sQH", session, seq, len(messages) if count is None else count)
            + b"".join(struct.pack("!H", len(msg)) + msg for msg in messages) + tail)


def ethernet(payload, *, src=SRC, dst=DST, ports=PORTS, eth_type=0x800, version=4, ihl=5,
             fragment=0x4000, protocol=17, ip_len=None, udp_len=None, udp_check="valid", bad_ip=False):
    options = b"\0" * (max(0, ihl - 5) * 4)
    udp_size = 8 + len(payload) if udp_len is None else udp_len
    udp = struct.pack("!4H", *ports, udp_size, 0) + payload
    if udp_check != "zero":
        verify = checksum(src + dst + struct.pack("!BBH", 0, 17, udp_size) + udp) or 0xFFFF
        if udp_check == "bad":
            verify = (verify ^ 1) or 2
        udp = udp[:6] + struct.pack("!H", verify) + udp[8:]
    ip_size = 20 + len(options) + len(udp) if ip_len is None else ip_len
    ip = struct.pack("!BBHHHBBH4s4s", version * 16 + ihl, 0, ip_size, 0x1234, fragment,
                     64, protocol, 0, src, dst) + options
    verify = checksum(ip) ^ int(bad_ip)
    ip = ip[:10] + struct.pack("!H", verify) + ip[12:]
    return bytes.fromhex("01005e010203020000000001") + struct.pack("!H", eth_type) + ip + udp


def frame(seq, messages=(), **kwargs):
    return ethernet(mold(seq, messages), **kwargs)


@dataclass
class Descriptor:
    frame: int
    offset: int
    seq: int
    epoch: int
    locate: int


class Replay:
    def __init__(self, depth, epoch_reset=0):
        self.depth = depth
        self.epoch_reset = epoch_reset
        self.tag = 0
        self.lines = []
        self.reset()

    def reset(self):
        self.lines.append("R")
        self.seq = self.faults = 0
        self.epoch = self.epoch_reset
        self.configured = self.armed = self.closed = False
        self.stats = dict.fromkeys(COUNTERS, 0)
        self.queue = []

    def fault(self, reason, *, parser_fault=True):
        if self.epoch == 0xFFFFFFFF:
            reason |= EXHAUSTED
        elif not self.faults:
            self.epoch += 1
        self.faults |= reason
        self.armed = False
        for bit, name in FAULT_COUNTERS.items():
            self.stats[name] += bool(reason & bit)
        if parser_fault and reason & (LENGTH | CHECKSUM):
            self.stats["invalid_frames"] += 1

    def config(self, seq, ready=True):
        self.lines.append(f"C {seq:x} {int(ready)}")
        if ready:
            assert not self.armed and not self.queue
            self.seq, self.faults = seq, 0
            self.epoch += 1
            self.configured, self.closed = True, False

    def arm(self):
        self.lines.append("A")
        self.armed = self.configured and not self.faults and not self.closed

    def disarm(self):
        self.lines.append("U")
        self.armed = False

    def check(self):
        words = [self.seq, self.faults, self.epoch, self.armed, self.closed, self.configured,
                 len(self.queue), *(self.stats[name] for name in COUNTERS)]
        self.lines.append("G " + " ".join(f"{word:x}" for word in words))

    def send(self, raw, *, mac=False, model=True, auto_check=True):
        self.tag += 1
        self.lines.append(f"F {self.tag:x} {len(raw):x} {int(mac)} " + " ".join(f"{byte:02x}" for byte in raw))
        if model:
            self.ingest(raw, self.tag, mac)
        if auto_check:
            self.check()

    def packet(self, seq, messages=(), **kwargs):
        self.send(frame(seq, messages, **kwargs))

    def drain(self):
        while self.queue:
            item = self.queue.pop(0)
            symbol = int.from_bytes(SYMBOLS[item.locate], "little")
            self.lines.append(f"D {item.frame:x} {item.offset:x} {item.seq:x} {item.epoch:x} "
                              f"{item.locate:x} {symbol:x}")
        self.check()

    def ingest(self, raw, tag, mac):
        if mac:
            self.fault(MAC)
            return
        if not self.configured or self.faults:
            return
        if not 14 <= len(raw) <= 1514:
            self.fault(LENGTH, parser_fault=len(raw) <= 1514)
            return
        if raw[12:14] != b"\x08\0":
            self.stats["unsupported_frames"] += 1
            return
        ip = raw[14:]
        if len(ip) < 20 or ip[0] >> 4 != 4 or ip[0] & 15 < 5:
            self.fault(LENGTH)
            return
        fragment = int.from_bytes(ip[6:8], "big")
        if ip[0] & 15 > 5 or fragment & 0x3FFF or ip[9] != 17:
            self.stats["unsupported_frames"] += 1
            return
        if ip[12:20] != SRC + DST:
            self.stats["foreign_frames"] += 1
            return
        udp = ip[20:]
        if len(udp) < 8:
            self.fault(LENGTH)
            return
        src_port, dst_port, udp_size, verify = struct.unpack_from("!4H", udp)
        if (src_port, dst_port) != PORTS:
            self.stats["foreign_frames"] += 1
            return
        if (len(udp) < 28 or fragment & 0x8000 or udp_size != len(udp)
                or struct.unpack_from("!H", ip, 2)[0] != len(ip)):
            self.fault(LENGTH)
            return
        if checksum(ip[:20]) or verify and checksum(SRC + DST + struct.pack("!BBH", 0, 17, len(udp)) + udp):
            self.fault(CHECKSUM)
            return

        session, first, count = struct.unpack_from("!10sQH", udp, 8)
        body = memoryview(udp)[28:]
        control = count in (0, 0xFFFF)
        end = first if control else first + count
        if control and body:
            self.fault(LENGTH)
            return
        if session != SESSION or self.closed and (count, first) != (0xFFFF, self.seq):
            self.fault(SESSION_FAULT)
            return
        if first > self.seq:
            self.fault(GAP)
            return
        if end > MAX_SEQ:
            self.fault(EXHAUSTED)
            return
        if first < self.seq < end:
            self.fault(OVERLAP)
            return
        if control:
            if first < self.seq:
                self.stats["duplicates"] += 1
            elif count == 0:
                self.stats["heartbeats"] += 1
            else:
                self.stats["end_sessions"] += 1
                self.closed, self.armed = True, False
            return

        admitted, filtered, offset = [], 0, 0
        for i in range(count):
            prefix = offset + 2
            if prefix > len(body):
                self.fault(LENGTH)
                return
            size = struct.unpack_from("!H", body, offset)[0]
            offset = prefix + size
            if size == 0 or offset > len(body):
                self.fault(LENGTH)
                return
            if first < self.seq:
                continue
            message = body[prefix:offset]
            if message[0] == ord("A"):
                if size != 36 or message[19] not in b"BS":
                    self.fault(LENGTH)
                    return
                locate = struct.unpack_from("!H", message, 1)[0]
                if locate in SYMBOLS:
                    admitted.append(Descriptor(tag, 62 + prefix, first + i, self.epoch, locate))
                    continue
            filtered += 1
        if offset != len(body):
            self.fault(LENGTH)
        elif first < self.seq:
            self.stats["duplicates"] += 1
        elif len(admitted) + len(self.queue) > self.depth:
            self.fault(OVERFLOW)
        else:
            self.seq = end
            self.stats["accepted_frames"] += 1
            self.stats["messages_admitted"] += len(admitted)
            self.stats["messages_filtered"] += filtered
            self.queue.extend(admitted)


def replay(seed, depth):
    run = Replay(depth)
    read_rng = random.Random(seed)
    base = 0x12345678FFFFFFFC
    run.packet(base, [add(12)])
    run.config(base)
    run.arm()
    run.config(base + 1, ready=False)
    for network in (
        {"eth_type": 0x8100}, {"eth_type": 0x88A8}, {"eth_type": 0x86DD},
        {"ihl": 6}, {"protocol": 6}, {"fragment": 0x2000}, {"fragment": 0x4001},
        {"src": DST}, {"dst": SRC}, {"ports": (16001, 17000)}, {"ports": (16000, 17001)},
    ):
        run.packet(base, [add(12)], **network)
    run.packet(base)
    run.packet(base - 1)
    run.packet(base, [add(12, b"B"), delete(), add(73), add(500, b"S")])
    if depth >= 4:
        run.send(frame(base + 4, [add(500, b"B"), delete()], udp_check="zero"), auto_check=False)
        item = run.queue[0]
        run.lines.append(f"P {item.frame:x} {item.offset:x}")
        run.check()
    run.drain()
    run.packet(base, [add(12), delete(), add(73), add(500)])
    run.packet(run.seq, [delete()] * 60)
    maximum = frame(run.seq, [add(500)] + [add(73)] * 14 + [delete()] * 42)
    assert len(maximum) == 1514
    run.send(maximum)
    run.drain()
    run.send(ethernet(mold(run.seq, count=0xFFFF)))
    run.send(ethernet(mold(run.seq, count=0xFFFF), udp_check="zero"))
    run.arm()
    run.check()
    run.packet(run.seq, [add(12)])

    # Resynchronization after each independent fault also verifies that the
    # sticky bit, epoch, expected sequence, and counters have the right lifetime.
    for raw in (
        frame(100, [add(12)], bad_ip=True),
        frame(100, [add(12), delete()], udp_check="bad"),
        frame(100, [add(12)], ip_len=37),
        frame(100, [add(12)], udp_len=65),
        frame(100, [add(12)], udp_len=67),
        frame(100, [add(12)], fragment=0x8000),
        frame(100, [add(12)], ihl=4),
        frame(100, [add(12)], version=6),
        frame(100, [add(12)])[:49],
        frame(100, [add(12)])[:39],
        frame(100, [add(12)])[:11],
        frame(100, [add(12)]) + b"\0",
        maximum + b"\0",
        ethernet(mold(100, [add(12)], session=ALT_SESSION)),
        frame(101),
        frame(101, [delete(), add(73)]),
        frame(99, [delete(), add(12)]),
        ethernet(mold(100, [add(12)], count=2)),
        ethernet(mold(100, [add(12)], count=2, tail=b"\0\x24A")),
        ethernet(mold(100, [add(12)], tail=b"\0")),
        ethernet(mold(100, count=0xFFFF, tail=b"\0")),
        frame(100, [add(12), b""]),
        frame(100, [add(12), add(500)[:-1]]),
        frame(100, [add(12), add(73, b"X")]),
        frame(100, [add(12)] * (depth + 1)),
    ):
        run.config(100)
        run.arm()
        run.send(raw)
        run.arm()
        run.check()

    run.config(MAX_SEQ - 1)
    run.arm()
    run.packet(MAX_SEQ - 1, [add(500)])
    run.drain()
    run.packet(MAX_SEQ, [add(500)])

    # Descriptor space exhaustion preserves a previously published frame and
    # requires it to be released before explicit resynchronization.
    run.config(400)
    run.arm()
    run.packet(400, [add(12)] * depth)
    run.packet(run.seq, [delete()])
    run.packet(run.seq, [add(500)])
    run.config(700, ready=False)
    run.drain()
    run.config(700)
    run.arm()
    run.packet(700, [add(12)] * 2)
    run.drain()

    # A MAC error arrives during the previous group's final stage beat.
    # The private reservation must abort before any descriptor is visible.
    run.send(frame(run.seq, [add(12)] * min(depth, 4)), model=False, auto_check=False)
    run.lines.append("W")
    run.send(b"\x81", mac=True)
    run.config(800)
    run.arm()
    for _ in range(3):
        run.send(frame(800), model=False, auto_check=False)
    run.fault(OVERFLOW)
    run.check()

    run.config(900)
    run.arm()
    run.send(frame(900, [add(12)] * 2), model=False, auto_check=False)
    run.lines.append("W")
    run.reset()
    run.check()
    run.config(base)
    run.arm()
    run.lines.append("X")
    run.fault(EXHAUSTED)
    run.check()
    run.config(base, ready=False)
    run.arm()
    run.check()
    run.reset()
    run.config(base)
    run.arm()
    for i in range(72):
        messages = [
            read_rng.choice([add(12, b"S", price=read_rng.randrange(1 << 32)),
                             add(500, shares=read_rng.randrange(1 << 32)), add(999), delete()])
            for _ in range(read_rng.randint(1, min(depth, 8)))
        ]
        run.packet(run.seq, messages, udp_check="zero" if i % 3 == 0 else "valid")
        run.drain()
    return "\n".join(run.lines) + "\n"


def epoch_replay(depth):
    run = Replay(depth, epoch_reset=0xFFFFFFFE)
    run.config(700)
    run.arm()
    run.packet(700, [add(500)])
    run.drain()
    run.packet(702)
    run.config(702, ready=False)
    run.arm()
    run.check()
    run.reset()
    run.check()
    return "\n".join(run.lines) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sim", type=Path, required=True)
    parser.add_argument("--depth", type=int, required=True)
    parser.add_argument("--seeds", type=int, nargs="+", default=[2, 5, 9, 16])
    parser.add_argument("--near-epoch", action="store_true")
    args = parser.parse_args()
    for seed in args.seeds:
        path = args.sim.parent / f"feed_{seed}.txt"
        path.write_text(epoch_replay(args.depth) if args.near_epoch else replay(seed, args.depth))
        subprocess.run([str(args.sim.resolve()), f"+FIXTURE={path}", f"+SEED={seed}"], check=True, timeout=90)


if __name__ == "__main__":
    main()
