#!/usr/bin/env python3
"""Assemble a tiny RV32I subset asm file into a hex image at 0xaaaaa000.

Supported: lui, auipc, jal, jalr, beq/bne/blt/bge/bltu/bgeu,
addi/slti/sltiu/xori/ori/andi/slli/srli/srai,
add/sub/sll/slt/sltu/xor/srl/sra/or/and,
lb/lh/lw/lbu/lhu, sb/sh/sw,
pkt.lb/pkt.lh/pkt.lw/pkt.valid/pkt.len/pkt.pop,
rdcycle/rdcycleh/rdinstret/rdinstreth, fence,
li (pseudo), j, nop, .word, labels.
"""

from __future__ import annotations

import argparse
import re
import struct
import sys
from pathlib import Path

RESET_PC = 0xAAAAA000

REG = {f"x{i}": i for i in range(32)}
REG.update(
    {
        "zero": 0,
        "ra": 1,
        "sp": 2,
        "gp": 3,
        "tp": 4,
        "t0": 5,
        "t1": 6,
        "t2": 7,
        "s0": 8,
        "fp": 8,
        "s1": 9,
        "a0": 10,
        "a1": 11,
        "a2": 12,
        "a3": 13,
        "a4": 14,
        "a5": 15,
        "a6": 16,
        "a7": 17,
        "s2": 18,
        "s3": 19,
        "s4": 20,
        "s5": 21,
        "s6": 22,
        "s7": 23,
        "s8": 24,
        "s9": 25,
        "s10": 26,
        "s11": 27,
        "t3": 28,
        "t4": 29,
        "t5": 30,
        "t6": 31,
    }
)


def parse_imm(tok: str, labels: dict[str, int], pc: int) -> int:
    tok = tok.strip()
    if tok == ".":
        return 0
    if tok in labels:
        return labels[tok] - pc
    if tok.startswith("%hi(") and tok.endswith(")"):
        return (parse_abs(tok[4:-1], labels) + 0x800) >> 12
    if tok.startswith("%lo(") and tok.endswith(")"):
        return parse_abs(tok[4:-1], labels) & 0xFFF
    return int(tok, 0)


def parse_abs(tok: str, labels: dict[str, int]) -> int:
    tok = tok.strip()
    if tok in labels:
        return labels[tok]
    return int(tok, 0)


def reg(tok: str) -> int:
    tok = tok.strip().lower()
    if tok not in REG:
        raise SystemExit(f"bad register {tok}")
    return REG[tok]


def enc_r(funct7, rs2, rs1, funct3, rd, opcode):
    return (funct7 << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode


def enc_i(imm, rs1, funct3, rd, opcode):
    imm &= 0xFFF
    return (imm << 20) | (rs1 << 15) | (funct3 << 12) | (rd << 7) | opcode


def enc_s(imm, rs2, rs1, funct3, opcode):
    imm &= 0xFFF
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (funct3 << 12) | ((imm & 0x1F) << 7) | opcode


def enc_b(imm, rs2, rs1, funct3, opcode):
    imm &= 0x1FFF
    return (
        ((imm >> 12) & 1) << 31
        | ((imm >> 5) & 0x3F) << 25
        | (rs2 << 20)
        | (rs1 << 15)
        | (funct3 << 12)
        | ((imm >> 1) & 0xF) << 8
        | ((imm >> 11) & 1) << 7
        | opcode
    )


def enc_u(imm, rd, opcode):
    return (imm & 0xFFFFF000) | (rd << 7) | opcode


def enc_j(imm, rd, opcode):
    imm &= 0x1FFFFF
    return (
        ((imm >> 20) & 1) << 31
        | ((imm >> 1) & 0x3FF) << 21
        | ((imm >> 11) & 1) << 20
        | ((imm >> 12) & 0xFF) << 12
        | (rd << 7)
        | opcode
    )


def parse_mem(operand: str):
    # imm(rs1)
    m = re.match(r"(-?(?:0x[0-9a-fA-F]+|\d+))\((\w+)\)", operand.strip())
    if not m:
        raise SystemExit(f"bad mem operand {operand}")
    return int(m.group(1), 0), reg(m.group(2))


def assemble(text: str) -> bytes:
    # strip comments
    lines = []
    for raw in text.splitlines():
        line = raw.split("#")[0].split(";")[0].strip()
        if line:
            lines.append(line)

    labels: dict[str, int] = {}
    # first pass
    pc = RESET_PC
    for line in lines:
        if line.endswith(":"):
            labels[line[:-1]] = pc
            continue
        # expand li into 1 or 2
        parts = re.split(r"[,\s]+", line)
        op = parts[0].lower()
        if op == "li":
            imm = int(parts[2], 0) & 0xffffffff
            imm = imm if imm < 0x80000000 else imm - 0x100000000
            if -2048 <= imm <= 2047:
                pc += 4
            else:
                pc += 8
        else:
            pc += 4

    # second pass
    words = []
    pc = RESET_PC
    for line in lines:
        if line.endswith(":"):
            continue
        parts = [p for p in re.split(r"[,\s]+", line) if p]
        op = parts[0].lower()
        inst = 0

        if op == "nop":
            inst = enc_i(0, 0, 0, 0, 0x13)
        elif op in ("rdcycle", "rdcycleh", "rdinstret", "rdinstreth"):
            csr = {"rdcycle":0xc00, "rdcycleh":0xc80, "rdinstret":0xc02, "rdinstreth":0xc82}[op]
            inst = enc_i(csr, 0, 2, reg(parts[1]), 0x73)
        elif op == "fence":
            inst = 0x0ff0000f
        elif op == ".word":
            inst = int(parts[1], 0) & 0xFFFFFFFF
        elif op == "li":
            rd = reg(parts[1])
            imm = int(parts[2], 0) & 0xFFFFFFFF
            simm = imm if imm < 0x80000000 else imm - 0x100000000
            if -2048 <= simm <= 2047:
                inst = enc_i(simm, 0, 0, rd, 0x13)
                words.append(inst)
                pc += 4
                continue
            else:
                hi = (imm + 0x800) >> 12
                lo = imm & 0xFFF
                if lo >= 0x800:
                    lo -= 0x1000
                words.append(enc_u(hi << 12, rd, 0x37))
                pc += 4
                words.append(enc_i(lo, rd, 0, rd, 0x13))
                pc += 4
                continue
        elif op == "j":
            imm = parse_imm(parts[1], labels, pc)
            inst = enc_j(imm, 0, 0x6F)
        elif op == "jal":
            if len(parts) == 2:
                rd, tgt = 1, parts[1]
            else:
                rd, tgt = reg(parts[1]), parts[2]
            inst = enc_j(parse_imm(tgt, labels, pc), rd, 0x6F)
        elif op == "jalr":
            if len(parts) == 2:
                rd, rs1, imm = 1, reg(parts[1]), 0
            elif "(" in parts[-1]:
                imm, rs1 = parse_mem(parts[-1] if len(parts) == 2 else parts[2] if len(parts) > 2 else parts[1])
                rd = reg(parts[1]) if len(parts) >= 3 else 1
            else:
                rd, rs1, imm = reg(parts[1]), reg(parts[2]), parse_imm(parts[3], labels, pc) if len(parts) > 3 else 0
            inst = enc_i(imm, rs1, 0, rd, 0x67)
        elif op == "lui":
            inst = enc_u(parse_abs(parts[2], labels), reg(parts[1]), 0x37)
        elif op == "auipc":
            inst = enc_u(parse_abs(parts[2], labels) << 12 if not parts[2].startswith("0x") else int(parts[2], 0), reg(parts[1]), 0x17)
            # allow raw immediate
            if parts[2].startswith("0x") or parts[2].lstrip("-").isdigit():
                inst = enc_u(int(parts[2], 0), reg(parts[1]), 0x17)
        elif op in ("beq", "bne", "blt", "bge", "bltu", "bgeu"):
            f3 = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}[op]
            inst = enc_b(parse_imm(parts[3], labels, pc), reg(parts[2]), reg(parts[1]), f3, 0x63)
        elif op in ("addi", "slti", "sltiu", "xori", "ori", "andi", "slli", "srli", "srai"):
            f3 = {"addi": 0, "slli": 1, "slti": 2, "sltiu": 3, "xori": 4, "srli": 5, "srai": 5, "ori": 6, "andi": 7}[op]
            imm = parse_imm(parts[3], labels, pc)
            if op == "srai":
                imm = (imm & 0x1F) | (0x20 << 5)
            elif op in ("slli", "srli"):
                imm = imm & 0x1F
            inst = enc_i(imm, reg(parts[2]), f3, reg(parts[1]), 0x13)
        elif op in ("add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"):
            f3 = {"add": 0, "sub": 0, "sll": 1, "slt": 2, "sltu": 3, "xor": 4, "srl": 5, "sra": 5, "or": 6, "and": 7}[op]
            f7 = 0x20 if op in ("sub", "sra") else 0
            inst = enc_r(f7, reg(parts[3]), reg(parts[2]), f3, reg(parts[1]), 0x33)
        elif op in ("lb", "lh", "lw", "lbu", "lhu"):
            f3 = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}[op]
            imm, rs1 = parse_mem(parts[2])
            inst = enc_i(imm, rs1, f3, reg(parts[1]), 0x03)
        elif op in ("sb", "sh", "sw"):
            f3 = {"sb": 0, "sh": 1, "sw": 2}[op]
            imm, rs1 = parse_mem(parts[2])
            inst = enc_s(imm, reg(parts[1]), rs1, f3, 0x23)
        elif op.startswith("pkt."):
            f3 = {"pkt.lb": 0, "pkt.lbu": 0, "pkt.lh": 1, "pkt.lhu": 1, "pkt.lw": 2, "pkt.valid": 3, "pkt.len": 4, "pkt.pop": 5}[op]
            if op == "pkt.pop":
                inst = enc_i(0, 0, f3, 0, 0x0B)
            elif op in ("pkt.valid", "pkt.len"):
                inst = enc_i(0, 0, f3, reg(parts[1]), 0x0B)
            else:
                if len(parts) == 2:
                    imm, rs1 = 0, 0
                    rd = reg(parts[1])
                else:
                    imm, rs1 = parse_mem(parts[2])
                    rd = reg(parts[1])
                inst = enc_i(imm, rs1, f3, rd, 0x0B)
        elif op in ("rdcycle", "rdcycleh", "rdinstret", "rdinstreth"):
            csr = {"rdcycle": 0xC00, "rdcycleh": 0xC80, "rdinstret": 0xC02, "rdinstreth": 0xC82}[op]
            inst = enc_i(csr, 0, 0b010, reg(parts[1]), 0x73)
        else:
            raise SystemExit(f"unsupported op {op} in: {line}")

        words.append(inst & 0xFFFFFFFF)
        pc += 4

    return b"".join(struct.pack("<I", w) for w in words)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("asm")
    ap.add_argument("-o", "--output", required=True)
    args = ap.parse_args()
    blob = assemble(Path(args.asm).read_text())
    out = Path(args.output)
    if out.suffix == ".bin":
        out.write_bytes(blob)
    else:
        lines = [f"@{RESET_PC:08x}"] + [f"{struct.unpack_from('<I', blob, i)[0]:08x}" for i in range(0, len(blob), 4)]
        out.write_text("\n".join(lines) + "\n")
    print(f"assembled {len(blob)} bytes -> {out}")


if __name__ == "__main__":
    main()
