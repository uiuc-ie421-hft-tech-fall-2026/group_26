#!/usr/bin/env python3
"""Compare serialized SEND instructions with scripted independent outcomes."""

from pathlib import Path

from asm2hex import assemble, enc_i
from elf2hex import ITCM_BYTES, RESET_PC, ROOT, write_hex
from rv32i_iss import CoreFault, ISS, Mem, PacketWindow
from test_pkt_v1 import GENERATION_BASE, MESSAGE, check_trace_and_events, run_sim


OUT = ROOT / "sim/obj_tx"
PREFIX = "lui s0, 0xaaab0000\nli t0, 10100\nsw t0, 0(s0)\n"
LOOP = PREFIX + """net.send a0
    beq a0, x0, bad
    li t0, 20200
    sw t0, 0(s0)
    net.send a1
    bne a1, x0, bad
    pkt.pop
    net.send x0
    addi a2, a0, 5
    j .
bad:
    .word 0xffffffff
"""


def cases():
    for name in ("normal", "reset_send_req", "reset_send_rsp"):
        yield name, LOOP, [True, False, True], [10100, 20200, 20200]
    yield "wrong_path", "j target\nnet.send a0\ntarget:\naddi a0, x0, 7\nj .\n", [], []
    yield "older_fault", "sw x0, 0(x0)\nnet.send a0\nj .\n", [], []
    yield "bad_rs1", f".word {enc_i(0, 1, 6, 10, 0x0B):#x}\nj .\n", [], []
    yield "bad_imm", f".word {enc_i(1, 0, 6, 10, 0x0B):#x}\nj .\n", [], []
    yield "stale_send", PREFIX + "net.send a0\naddi a1, a0, 1\nj .\n", [True], [10100]


def check_case(name, program, results, prices, seed):
    directory = OUT / "core" / f"{name}_{seed}"
    directory.mkdir(parents=True, exist_ok=True)
    image = directory / "itcm.hex"
    code = assemble(program)
    write_hex(image, code.ljust(ITCM_BYTES, b"\0"), 0)
    frames = [MESSAGE, MESSAGE]
    opts = [f"+SENDS={directory / 'sends.txt'}"]
    if name == "wrong_path" and not seed:
        opts.append("+CHECK_WRONG_SEND")
    run_sim(directory, image, frames, seed, mode=name, extra=opts, simulator=OUT / "Vtb_pkt_v1")

    mem = Mem()
    mem.bytes.update({RESET_PC + offset: byte for offset, byte in enumerate(code)})
    iss = ISS(mem, PacketWindow(frames), packet_v1=True, send_results=results,
              dmem_faults=[0] if name == "older_fault" else [])
    rows = []
    expected_fault = (0, 0, 0, 0)
    expected_sends = []
    for _ in range(100):
        instruction = mem.read32(iss.pc)
        if (instruction & 0x7F) == 0x0B and (instruction >> 12) & 7 == 6:
            if name == "stale_send" or name in ("normal", "reset_send_req", "reset_send_rsp"):
                attempt = len(expected_sends)
                expected_sends.append((GENERATION_BASE + iss.pkt.idx, prices[attempt], iss.order, int(results[attempt])))
            if name == "stale_send":
                returned = GENERATION_BASE ^ 0x1_00000001
                expected_fault = (5, iss.pc, instruction, returned & 0xFFFFFFFF)
                break
        try:
            rows.append(iss.step())
        except CoreFault as fault:
            expected_fault = (fault.code, fault.pc, fault.inst, fault.value)
            break
        if iss.halted:
            break
    else:
        raise AssertionError("reference did not finish")
    check_trace_and_events(directory, iss, rows)
    found = [(int(g, 16), int(p), int(i), int(result))
             for g, p, i, result in (line.split() for line in (directory / "sends.txt").read_text().splitlines())]
    assert found == expected_sends, (directory, found, expected_sends)
    code, pc, inst, value, *_ = (directory / "state.txt").read_text().split()
    assert (int(code), int(pc, 16), int(inst, 16), int(value, 16)) == expected_fault, directory
    return len(found)


def main():
    total = attempts = 0
    for name, program, replies, prices in cases():
        for seed in (0, 2, 5, 9):
            attempts += check_case(name, program, replies, prices, seed)
            total += 1
    print(f"PASS SEND core: {total} RTL/ISS comparisons, {attempts} delayed attempts")


if __name__ == "__main__":
    main()
