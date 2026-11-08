#!/usr/bin/env python3
"""Minimal RV32I + PKT.* instruction-set simulator for NettSend commit traces.

Usage:
  python3 tools/rv32i_iss.py --mem hexfile [--pkt fixture.bin] [--max-inst N] [--trace out.csv]

Trace columns: order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop
"""

from __future__ import annotations

import argparse
import struct
import sys
from pathlib import Path

RESET_PC = 0xAAAAA000
OP_PKT = 0x0B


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


class ISS:
    def __init__(self, mem: Mem, pkt: PacketWindow | None = None) -> None:
        self.mem = mem
        self.pkt = pkt or PacketWindow([])
        self.x = [0] * 32
        self.taint = [False] * 32  # cycle-derived values
        self.pc = RESET_PC
        self.order = 0
        self.cycle = 0
        self.instret = 0
        self.halted = False

    def set_x(self, rd: int, val: int, tainted: bool = False) -> None:
        if rd != 0:
            self.x[rd] = u32(val)
            self.taint[rd] = tainted

    def step(self) -> dict:
        if self.halted:
            raise RuntimeError("ISS halted")
        # Approximate free-running cycle: advance a few ticks per instruction
        self.cycle += 4
        pc = self.pc
        inst = self.mem.read32(pc)
        opcode = inst & 0x7F
        rd = (inst >> 7) & 0x1F
        funct3 = (inst >> 12) & 0x7
        rs1 = (inst >> 15) & 0x1F
        rs2 = (inst >> 20) & 0x1F
        funct7 = (inst >> 25) & 0x7F
        csr = (inst >> 20) & 0xFFF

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
        tainted = False

        # Infinite jal x0,0 or ebreak halt
        if inst == 0x0000006F or inst == 0x00100073:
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
            mem_addr = addr & ~3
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
            mem_addr = addr & ~3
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
        elif opcode == OP_PKT:
            off = u32(self.x[rs1] + i_imm)
            if funct3 == 0:  # LB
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
                rd_wdata = 1 if self.pkt.valid else 0
                reg_we = True
            elif funct3 == 4:  # LEN
                rd_wdata = self.pkt.length
                reg_we = True
            elif funct3 == 5:  # POP
                self.pkt.pop()
                pkt_pop = 1
                reg_we = False
        elif opcode == 0x73:  # SYSTEM
            if funct3 == 0b010 and rs1 == 0:
                if csr == 0xC00:
                    rd_wdata = u32(self.cycle)
                    tainted = True
                    reg_we = True
                elif csr == 0xC80:
                    rd_wdata = u32(self.cycle >> 32)
                    tainted = True
                    reg_we = True
                elif csr == 0xC02:
                    rd_wdata = u32(self.instret)
                    reg_we = True
                elif csr == 0xC82:
                    rd_wdata = u32(self.instret >> 32)
                    reg_we = True
                else:
                    reg_we = False
            else:
                reg_we = False
        else:
            raise RuntimeError(f"unsupported opcode {opcode:#x} at {pc:#x}")

        # Propagate taint through ALU/register ops
        if opcode in (0x13, 0x33, 0x67, 0x03) and reg_we:
            tainted = tainted or self.taint[rs1] or (opcode in (0x33, 0x23) and self.taint[rs2])
        if opcode == 0x23:
            tainted = tainted or self.taint[rs1] or self.taint[rs2]

        # x0 writes are discarded; match DUT monitor (regf_we false ⇒ rd_wdata 0)
        if reg_we and rd != 0:
            self.set_x(rd, rd_wdata, tainted)
        else:
            rd = 0
            rd_wdata = 0
            reg_we = False

        rec = {
            "order": self.order,
            "pc": pc,
            "inst": inst,
            "rd": rd if reg_we else 0,
            "rd_wdata": rd_wdata if reg_we else 0,
            "mem_addr": mem_addr,
            "mem_rmask": mem_rmask,
            "mem_wmask": mem_wmask,
            "mem_wdata": mem_wdata,
            "mem_rdata": mem_rdata,
            "pkt_pop": pkt_pop,
            "taint": 1 if tainted else 0,
        }
        self.order += 1
        self.instret += 1
        self.pc = next_pc
        return rec


def write_trace(path: Path, rows: list[dict]) -> None:
    hdr = "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop,taint"
    lines = [hdr]
    for r in rows:
        lines.append(
            f"{r['order']},{r['pc']:08x},{r['inst']:08x},{r['rd']},"
            f"{r['rd_wdata']:08x},{r['mem_addr']:08x},{r['mem_rmask']:x},"
            f"{r['mem_wmask']:x},{r['mem_wdata']:08x},{r['mem_rdata']:08x},"
            f"{r['pkt_pop']},{r.get('taint', 0)}"
        )
    path.write_text("\n".join(lines) + "\n")


def _parse_row(line: str) -> list[str]:
    return line.split(",")


def _csr_rdata_fuzzy(inst_hex: str) -> bool:
    """Cycle and instret absolute values differ between ISS and pipelined DUT."""
    try:
        inst = int(inst_hex, 16)
    except ValueError:
        return False
    if (inst & 0x7F) != 0x73:
        return False
    if ((inst >> 12) & 0x7) != 0b010:
        return False
    if ((inst >> 15) & 0x1F) != 0:
        return False
    return ((inst >> 20) & 0xFFF) in (0xC00, 0xC80, 0xC02, 0xC82)


def compare_traces(ref: Path, dut: Path) -> int:
    rlines = [ln for ln in ref.read_text().splitlines() if ln and not ln.startswith("order")]
    dlines = [ln for ln in dut.read_text().splitlines() if ln and not ln.startswith("order")]
    n = min(len(rlines), len(dlines))
    errs = 0
    for i in range(n):
        rp = _parse_row(rlines[i])
        dp = _parse_row(dlines[i])
        # Columns: order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop[,taint]
        rtaint = int(rp[11]) if len(rp) > 11 else 0
        dtaint = int(dp[11]) if len(dp) > 11 else 0
        fuzzy = (
            rtaint
            or dtaint
            or _csr_rdata_fuzzy(rp[2])
            or _csr_rdata_fuzzy(dp[2])
        )
        # Always compare order, pc, inst, rd, mem_addr, masks, mem_rdata, pkt_pop
        keys = [0, 1, 2, 3, 5, 6, 7, 9, 10]
        if not fuzzy:
            keys.extend([4, 8])  # rd_wdata, mem_wdata
        mismatch = False
        for k in keys:
            if k >= len(rp) or k >= len(dp) or rp[k] != dp[k]:
                mismatch = True
                break
        if mismatch:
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
    """Parse frames.bin: repeated (u16 LE length, length bytes)."""
    data = path.read_bytes()
    frames: list[bytes] = []
    i = 0
    while i + 2 <= len(data):
        ln = data[i] | (data[i + 1] << 8)
        i += 2
        if i + ln > len(data):
            raise ValueError(f"truncated frame in {path}")
        frames.append(data[i : i + ln])
        i += ln
    return frames


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--mem", required=True, help="memory hex (byte-per-line or word)")
    ap.add_argument("--base", default=hex(RESET_PC))
    ap.add_argument("--pkt", action="append", default=[], help="packet frame bin (repeatable)")
    ap.add_argument(
        "--frames",
        type=Path,
        help="multi-frame fixture (u16 LE length + bytes per frame)",
    )
    ap.add_argument("--max-inst", type=int, default=100000)
    ap.add_argument("--trace", type=Path, help="write CSV trace")
    ap.add_argument("--compare", type=Path, help="compare against DUT CSV")
    args = ap.parse_args()

    mem = Mem()
    mem.load_hex32(Path(args.mem), int(args.base, 0))
    frames = [Path(p).read_bytes() for p in args.pkt]
    if args.frames:
        frames.extend(load_frames_bin(args.frames))
    iss = ISS(mem, PacketWindow(frames))
    rows = []
    for _ in range(args.max_inst):
        if iss.halted:
            break
        rows.append(iss.step())
        if iss.halted:
            break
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
