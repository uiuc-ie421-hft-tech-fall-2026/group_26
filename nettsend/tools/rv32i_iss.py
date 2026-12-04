#!/usr/bin/env python3
"""Minimal RV32I + PKT.* instruction-set simulator for NettSend commit traces.

Usage:
  python3 tools/rv32i_iss.py --mem hexfile [--pkt fixture.bin] [--max-inst N] [--trace out.csv]

Trace columns: order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop
"""

from __future__ import annotations

import argparse
import csv
import struct
import sys
from pathlib import Path

RESET_PC = 0xAAAAA000
OP_PKT = 0x0B
PKT_VIEW_BASE = 0xAAAB7000
PKT_VIEW_SIZE = 0x800
PKT_METADATA = {
    0x40000000: "version", 0x40000004: "status", 0x40000008: "length",
    0x40000010: "sequence_lo", 0x40000014: "sequence_hi",
    0x40000020: "ingress_lo", 0x40000024: "ingress_hi",
}
PKT_SEQUENCE_BASE = 0xFEDCBA9876543210
PKT_INGRESS_BASE = 0x89ABCDEF01234567


class Mem:
    def __init__(self) -> None:
        self.bytes: dict[int, int] = {}

    def load_hex32(self, path: Path, base: int = RESET_PC) -> None:
        addr = base
        for line in path.read_text().splitlines():
            line = line.strip()
            if not line or line.startswith("@"):
                if line.startswith("@"):
                    addr = int(line[1:], 16)
                continue
            # support both one-byte-per-line and word hex
            parts = line.split()
            if len(parts) == 1 and len(parts[0]) == 8:
                word = int(parts[0], 16)
                for i in range(4):
                    self.bytes[addr + i] = (word >> (8 * i)) & 0xFF
                addr += 4
            else:
                for p in parts:
                    self.bytes[addr] = int(p, 16) & 0xFF
                    addr += 1

    def load_bin(self, path: Path, base: int) -> None:
        data = path.read_bytes()
        for i, b in enumerate(data):
            self.bytes[base + i] = b

    def read32(self, addr: int) -> int:
        v = 0
        for i in range(4):
            v |= self.bytes.get((addr + i) & 0xFFFFFFFF, 0) << (8 * i)
        return v

    def write_masked(self, addr: int, wmask: int, wdata: int) -> None:
        for i in range(4):
            if (wmask >> i) & 1:
                self.bytes[(addr + i) & 0xFFFFFFFF] = (wdata >> (8 * i)) & 0xFF


class PacketWindow:
    def __init__(self, frames: list[bytes]) -> None:
        self.frames = frames
        self.idx = 0

    @property
    def valid(self) -> bool:
        return self.idx < len(self.frames)

    @property
    def length(self) -> int:
        return len(self.frames[self.idx]) if self.valid else 0

    def byte(self, off: int) -> int:
        if not self.valid or off < 0 or off >= self.length:
            return 0
        return self.frames[self.idx][off]

    def pop(self) -> None:
        if self.valid:
            self.idx += 1


def sext(val: int, bits: int) -> int:
    sign = 1 << (bits - 1)
    return (val & (sign - 1)) - (val & sign)


def u32(x: int) -> int:
    return x & 0xFFFFFFFF


class CoreFault(RuntimeError):
    def __init__(self, code: int, pc: int, inst: int, value: int):
        self.code, self.pc, self.inst, self.value = code, pc, inst, u32(value)
        super().__init__(f"core fault {code} at {pc:#x}: inst={inst:#x} value={self.value:#x}")


def validate_encoding(inst: int, *, enable_send=False) -> int:
    """Independent executable subset: 0 legal, 1 illegal, 2 unsupported CSR."""
    op, f3, f7 = inst & 127, (inst >> 12) & 7, inst >> 25
    rs1, rd = (inst >> 15) & 31, (inst >> 7) & 31
    if op in (0x37, 0x17, 0x6f):
        return 0
    if op == 0x67:
        return 0 if f3 == 0 else 1
    if op == 0x63:
        return 0 if f3 in (0, 1, 4, 5, 6, 7) else 1
    if op == 0x13:
        return 1 if (f3 == 1 and f7 != 0) or (f3 == 5 and f7 not in (0, 0x20)) else 0
    if op == 0x33:
        return 0 if f7 == 0 or (f7 == 0x20 and f3 in (0, 5)) else 1
    if op == 0x03:
        return 0 if f3 in (0, 1, 2, 4, 5) else 1
    if op == 0x23:
        return 0 if f3 in (0, 1, 2) else 1
    if op == 0x0b:
        return 1 if f3 > (6 if enable_send else 5) or (f3 >= 3 and (rs1 or inst >> 20)) or (f3 == 5 and rd) else 0
    if op == 0x0f:
        return 0 if f3 == 0 and not (inst >> 28 or rs1 or rd) else 1
    if op == 0x73:
        if f3 == 0:
            return 1
        return 0 if f3 in (2, 3, 6, 7) and rs1 == 0 and inst >> 20 in (0xc00, 0xc80, 0xc02, 0xc82) else 2
    return 1


class ISS:
    def __init__(self, mem: Mem, pkt: PacketWindow | None = None, *, csr_events=None,
                 initial_instret: int = 0, imem_faults=(), dmem_faults=(), packet_v1=False,
                 packet_availability=None, send_results=None) -> None:
        self.mem = mem
        self.pkt = pkt or PacketWindow([])
        self.x = [0] * 32
        self.pc = RESET_PC
        self.order = 0
        self.halted = False
        self.csr_events = csr_events or {}
        self.initial_instret = initial_instret
        self.imem_faults, self.dmem_faults = set(imem_faults), set(dmem_faults)

        self.packet_v1 = packet_v1
        self.packet_availability = packet_availability
        self.send_results = None if send_results is None else iter(send_results)
        self.packet_read_fault = 0
        self.packet_requests = []
        self.packet_releases = []

    def read_message(self, offset: int, width: int) -> bytes:
        if not self.pkt.valid:
            reason = 1
        elif offset < 0:
            reason = 2
        elif offset > 0xffffffff:
            reason = 3
        elif offset + width > self.pkt.length:
            reason = 4
        else:
            self.packet_requests.append((offset, width))
            return self.pkt.frames[self.pkt.idx][offset:offset + width]
        self.packet_read_fault = self.packet_read_fault or reason
        return bytes(width)

    def set_x(self, rd: int, val: int) -> None:
        if rd != 0:
            self.x[rd] = u32(val)

    def step(self) -> dict:
        if self.halted:
            raise RuntimeError("ISS halted")
        pc = self.pc
        inst = self.mem.read32(pc)
        if pc in self.imem_faults:
            raise CoreFault(4, pc, 0, pc)
        fault = validate_encoding(inst, enable_send=self.packet_v1 and self.send_results is not None)
        if fault:
            raise CoreFault(fault, pc, inst, inst >> 20 if fault == 2 else inst)
        opcode = inst & 0x7F
        rd = (inst >> 7) & 0x1F
        funct3 = (inst >> 12) & 0x7
        rs1 = (inst >> 15) & 0x1F
        rs2 = (inst >> 20) & 0x1F
        funct7 = (inst >> 25) & 0x7F

        i_imm = sext((inst >> 20) & 0xFFF, 12)
        s_imm = sext(((inst >> 25) << 5) | ((inst >> 7) & 0x1F), 12)
        b_imm = sext(
            (((inst >> 31) & 1) << 12)
            | (((inst >> 7) & 1) << 11)
            | (((inst >> 25) & 0x3F) << 5)
            | (((inst >> 8) & 0xF) << 1),
            13,
        )
        u_imm = inst & 0xFFFFF000
        j_imm = sext(
            (((inst >> 31) & 1) << 20)
            | (((inst >> 12) & 0xFF) << 12)
            | (((inst >> 20) & 1) << 11)
            | (((inst >> 21) & 0x3FF) << 1),
            21,
        )

        next_pc = u32(pc + 4)
        rd_wdata = 0
        reg_we = False
        mem_addr = 0
        mem_rmask = 0
        mem_wmask = 0
        mem_wdata = 0
        mem_rdata = 0
        pkt_pop = 0

        # Test-harness terminator; EBREAK faults in validate_encoding above.
        if inst == 0x0000006F:
            self.halted = True
            next_pc = pc

        elif opcode == 0x37:  # LUI
            rd_wdata = u_imm
            reg_we = True
        elif opcode == 0x17:  # AUIPC
            rd_wdata = u32(pc + u_imm)
            reg_we = True
        elif opcode == 0x6F:  # JAL
            rd_wdata = u32(pc + 4)
            reg_we = True
            next_pc = u32(pc + j_imm)
        elif opcode == 0x67:  # JALR
            rd_wdata = u32(pc + 4)
            reg_we = True
            next_pc = u32(self.x[rs1] + i_imm) & ~1
        elif opcode == 0x63:  # BRANCH
            a, b = self.x[rs1], self.x[rs2]
            taken = {
                0: a == b,
                1: a != b,
                4: sext(a, 32) < sext(b, 32),
                5: sext(a, 32) >= sext(b, 32),
                6: a < b,
                7: a >= b,
            }.get(funct3, False)
            if taken:
                next_pc = u32(pc + b_imm)
        elif opcode == 0x03:  # LOAD
            addr = u32(self.x[rs1] + i_imm)
            width = {0:1, 1:2, 2:4, 4:1, 5:2}[funct3]
            if addr % width: raise CoreFault(3, pc, inst, addr)
            if (addr & ~3) in self.dmem_faults: raise CoreFault(4, pc, inst, addr)
            mem_addr = addr & ~3
            if self.packet_v1 and PKT_VIEW_BASE <= addr < PKT_VIEW_BASE + PKT_VIEW_SIZE:
                field = self.read_message(addr - PKT_VIEW_BASE, width)
                word = int.from_bytes(field, "little") << (8 * (addr & 3))
            elif self.packet_v1 and mem_addr in PKT_METADATA:
                if width != 4:
                    raise CoreFault(4, pc, inst, addr)
                sequence = PKT_SEQUENCE_BASE + self.pkt.idx if self.pkt.valid else 0
                ingress = PKT_INGRESS_BASE + self.pkt.idx if self.pkt.valid else 0
                words = {
                    "version": 1,
                    "status": int(self.pkt.valid) | (8 if self.packet_read_fault else 0),
                    "length": self.pkt.length,
                    "sequence_lo": u32(sequence),
                    "sequence_hi": sequence >> 32,
                    "ingress_lo": u32(ingress),
                    "ingress_hi": ingress >> 32,
                }
                word = words[PKT_METADATA[mem_addr]]
            else:
                word = self.mem.read32(mem_addr)
            mem_rdata = word
            if funct3 == 0:  # LB
                mem_rmask = 1 << (addr & 3)
                byte = (word >> (8 * (addr & 3))) & 0xFF
                rd_wdata = sext(byte, 8)
            elif funct3 == 1:  # LH
                mem_rmask = 3 << (addr & 3)
                half = (word >> (8 * (addr & 2))) & 0xFFFF
                rd_wdata = sext(half, 16)
            elif funct3 == 2:  # LW
                mem_rmask = 0xF
                rd_wdata = word
            elif funct3 == 4:  # LBU
                mem_rmask = 1 << (addr & 3)
                rd_wdata = (word >> (8 * (addr & 3))) & 0xFF
            elif funct3 == 5:  # LHU
                mem_rmask = 3 << (addr & 3)
                rd_wdata = (word >> (8 * (addr & 2))) & 0xFFFF
            reg_we = True
        elif opcode == 0x23:  # STORE
            addr = u32(self.x[rs1] + s_imm)
            if addr % (1 << funct3): raise CoreFault(3, pc, inst, addr)
            if (addr & ~3) in self.dmem_faults: raise CoreFault(4, pc, inst, addr)
            mem_addr = addr & ~3
            if self.packet_v1 and (PKT_VIEW_BASE <= addr < PKT_VIEW_BASE + PKT_VIEW_SIZE or
                                   mem_addr in PKT_METADATA):
                raise CoreFault(4, pc, inst, addr)
            rs2v = self.x[rs2]
            if funct3 == 0:  # SB
                mem_wmask = 1 << (addr & 3)
                mem_wdata = (rs2v & 0xFF) << (8 * (addr & 3))
            elif funct3 == 1:  # SH
                mem_wmask = 3 << (addr & 2)
                mem_wdata = (rs2v & 0xFFFF) << (8 * (addr & 2))
            elif funct3 == 2:  # SW
                mem_wmask = 0xF
                mem_wdata = rs2v
            self.mem.write_masked(mem_addr, mem_wmask, mem_wdata)
        elif opcode == 0x13:  # OP-IMM
            a = self.x[rs1]
            shamt = i_imm & 0x1F
            if funct3 == 0:
                rd_wdata = u32(a + i_imm)
            elif funct3 == 1:
                rd_wdata = u32(a << shamt)
            elif funct3 == 2:
                rd_wdata = 1 if sext(a, 32) < i_imm else 0
            elif funct3 == 3:
                rd_wdata = 1 if a < u32(i_imm) else 0
            elif funct3 == 4:
                rd_wdata = a ^ u32(i_imm)
            elif funct3 == 5:
                if (funct7 >> 5) & 1:
                    rd_wdata = u32(sext(a, 32) >> shamt)
                else:
                    rd_wdata = a >> shamt
            elif funct3 == 6:
                rd_wdata = a | u32(i_imm)
            elif funct3 == 7:
                rd_wdata = a & u32(i_imm)
            reg_we = True
        elif opcode == 0x33:  # OP
            a, b = self.x[rs1], self.x[rs2]
            shamt = b & 0x1F
            if funct3 == 0:
                rd_wdata = u32(a - b) if (funct7 >> 5) & 1 else u32(a + b)
            elif funct3 == 1:
                rd_wdata = u32(a << shamt)
            elif funct3 == 2:
                rd_wdata = 1 if sext(a, 32) < sext(b, 32) else 0
            elif funct3 == 3:
                rd_wdata = 1 if a < b else 0
            elif funct3 == 4:
                rd_wdata = a ^ b
            elif funct3 == 5:
                if (funct7 >> 5) & 1:
                    rd_wdata = u32(sext(a, 32) >> shamt)
                else:
                    rd_wdata = a >> shamt
            elif funct3 == 6:
                rd_wdata = a | b
            elif funct3 == 7:
                rd_wdata = a & b
            reg_we = True
        elif opcode == 0x0f:  # FENCE: this single-hart reference has no pending requests.
            pass
        elif opcode == 0x73:
            address = inst >> 20
            if address in (0xc02, 0xc82):
                counter = (self.initial_instret + self.order) & 0xffffffffffffffff
                if self.order in self.csr_events and self.csr_events[self.order][1] != counter:
                    raise RuntimeError("external retirement sample disagrees with ISS instruction count")
            else:
                if self.order not in self.csr_events:
                    raise RuntimeError("cycle CSR requires independent testbench clock samples")
                counter = self.csr_events[self.order][0]
            rd_wdata = (counter >> (32 if address in (0xc80, 0xc82) else 0)) & 0xffffffff
            reg_we = True
        elif opcode == OP_PKT:
            off = u32(self.x[rs1] + i_imm)
            if self.packet_v1 and funct3 <= 2:
                rd_wdata = int.from_bytes(self.read_message(self.x[rs1] + i_imm, 1 << funct3), "big")
                reg_we = True
            elif funct3 == 0:  # LB
                rd_wdata = self.pkt.byte(off)
                reg_we = True
            elif funct3 == 1:  # LH
                rd_wdata = (self.pkt.byte(off) << 8) | self.pkt.byte(off + 1)
                reg_we = True
            elif funct3 == 2:  # LW
                rd_wdata = (
                    (self.pkt.byte(off) << 24)
                    | (self.pkt.byte(off + 1) << 16)
                    | (self.pkt.byte(off + 2) << 8)
                    | self.pkt.byte(off + 3)
                )
                reg_we = True
            elif funct3 == 3:  # VALID
                rd_wdata = int(self.pkt.valid)
                if self.packet_availability is not None:
                    rd_wdata = self.packet_availability[self.order]
                    if rd_wdata not in (0, 1) or (rd_wdata and not self.pkt.valid):
                        raise RuntimeError("invalid feeder availability sample")
                reg_we = True
            elif funct3 == 4:  # LEN
                rd_wdata = self.pkt.length
                reg_we = True
            elif funct3 == 5:  # POP
                if self.packet_v1:
                    self.packet_releases.append((self.pkt.idx, int(self.pkt.valid), self.order))
                    if self.pkt.valid:
                        self.packet_read_fault = 0
                self.pkt.pop()
                pkt_pop = 1
                reg_we = False
            elif funct3 == 6:  # SEND
                rd_wdata = int(next(self.send_results))
                reg_we = True
        else:
            raise RuntimeError(f"unsupported opcode {opcode:#x} at {pc:#x}")

        if next_pc & 3:
            raise CoreFault(3, pc, inst, next_pc)
        if reg_we and rd != 0:
            rd_wdata = u32(rd_wdata)
            self.set_x(rd, rd_wdata)
        else:
            reg_we = False
            rd = 0
            rd_wdata = 0

        rec = {
            "order": self.order,
            "pc": pc,
            "next_pc": next_pc,
            "inst": inst,
            "rd": rd if reg_we else 0,
            "rd_wdata": rd_wdata if reg_we else 0,
            "mem_addr": mem_addr,
            "mem_rmask": mem_rmask,
            "mem_wmask": mem_wmask,
            "mem_wdata": mem_wdata,
            "mem_rdata": mem_rdata,
            "pkt_pop": pkt_pop,
        }
        self.order += 1
        self.pc = next_pc
        return rec


def write_trace(path: Path, rows: list[dict]) -> None:
    hdr = "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop"
    lines = [hdr]
    for r in rows:
        lines.append(
            f"{r['order']},{r['pc']:08x},{r['inst']:08x},{r['rd']},"
            f"{r['rd_wdata']:08x},{r['mem_addr']:08x},{r['mem_rmask']:x},"
            f"{r['mem_wmask']:x},{r['mem_wdata']:08x},{r['mem_rdata']:08x},{r['pkt_pop']}"
        )
    path.write_text("\n".join(lines) + "\n")


def compare_traces(ref: Path, dut: Path) -> int:
    rlines = [ln for ln in ref.read_text().splitlines() if ln and not ln.startswith("order")]
    dlines = [ln for ln in dut.read_text().splitlines() if ln and not ln.startswith("order")]
    n = min(len(rlines), len(dlines))
    errs = 0
    for i in range(n):
        if rlines[i] != dlines[i]:
            print(f"MISMATCH line {i+1}")
            print(f"  ref: {rlines[i]}")
            print(f"  dut: {dlines[i]}")
            errs += 1
            if errs >= 10:
                break
    if len(rlines) != len(dlines):
        print(f"LENGTH mismatch ref={len(rlines)} dut={len(dlines)}")
        errs += 1
    if errs == 0:
        print(f"PASS {n} instructions")
    return errs


def load_frames_bin(path: Path) -> list[bytes]:
    data = path.read_bytes()
    frames = []
    cursor = 0
    while cursor < len(data):
        if cursor + 2 > len(data):
            raise ValueError(f"truncated frame length in {path}")
        length = int.from_bytes(data[cursor:cursor + 2], "little")
        cursor += 2
        if length == 0 or cursor + length > len(data):
            raise ValueError(f"invalid frame length in {path}")
        frames.append(data[cursor:cursor + length])
        cursor += length
    return frames


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mem", required=True, help="memory hex (byte-per-line or word)")
    ap.add_argument("--base", default=hex(RESET_PC))
    ap.add_argument("--pkt", action="append", default=[], help="packet frame bin (repeatable)")
    ap.add_argument("--frames", type=Path, help="length-prefixed little-endian frame file")
    ap.add_argument("--max-inst", type=int, default=100000)
    ap.add_argument("--trace", type=Path, help="write CSV trace")
    ap.add_argument("--compare", type=Path, help="compare against DUT CSV")
    ap.add_argument("--csr-events", type=Path, help="independently edge-counted CSR sample timestamps")
    ap.add_argument("--pkt-availability", type=Path, help="stream-side packet availability at PKT.VALID samples")
    args = ap.parse_args()
    csr_events = {}
    if args.csr_events:
        with args.csr_events.open() as stream:
            for row in csv.DictReader(stream):
                order = int(row["order"])
                if order in csr_events: raise RuntimeError("duplicate CSR event identity")
                csr_events[order] = (int(row["cycle"], 16), int(row["instret"], 16))

    mem = Mem()
    mem.load_hex32(Path(args.mem), int(args.base, 0))
    if args.frames and args.pkt:
        ap.error("choose --frames or --pkt")
    frames = load_frames_bin(args.frames) if args.frames else [Path(p).read_bytes() for p in args.pkt]
    availability = None
    if args.pkt_availability:
        availability = {}
        with args.pkt_availability.open() as stream:
            for row in csv.DictReader(stream):
                order = int(row["order"])
                if order in availability:
                    raise RuntimeError("duplicate feeder availability sample")
                availability[order] = int(row["valid"])
    iss = ISS(mem, PacketWindow(frames), csr_events=csr_events, packet_availability=availability)
    rows = []
    for _ in range(args.max_inst):
        if iss.halted:
            break
        rows.append(iss.step())
        if iss.halted:
            break
    if not iss.halted:
        raise RuntimeError("ISS did not terminate before instruction limit")
    if args.trace:
        write_trace(args.trace, rows)
        print(f"wrote {len(rows)} records to {args.trace}")
    if args.compare:
        if not args.trace:
            tmp = Path("/tmp/iss_trace.csv")
            write_trace(tmp, rows)
            return compare_traces(tmp, args.compare)
        return compare_traces(args.trace, args.compare)
    return 0


if __name__ == "__main__":
    sys.exit(main())
