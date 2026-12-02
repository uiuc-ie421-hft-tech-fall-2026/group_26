#!/usr/bin/env python3
"""Compare the synchronous packet interface against the RV32I reference."""

from pathlib import Path
import subprocess

from asm2hex import RESET_PC, assemble, enc_i
from elf2hex import ITCM_BYTES, ROOT, write_hex
from rv32i_iss import CoreFault, ISS, Mem, PacketWindow, write_trace

OUT = ROOT / "sim/obj_pkt_v1"
SEEDS = (2, 5, 9, 16)
SETUP = "li s0, 0xaaab7000\nli s1, 0x40000000\n"
STATUS = "lw a6, 4(s1)\n"
MESSAGE = bytes((0x83 + index * 53) & 255 for index in range(36))


class RejectingISS(ISS):
    def read_message(self, offset, width):
        requests = len(self.packet_requests)
        result = super().read_message(offset, width)
        if len(self.packet_requests) != requests:
            self.packet_read_fault = self.packet_read_fault or 4
            return bytes(width)
        return result


def scenarios():
    end = "j .\n"
    for width, name in ((1, "lbu"), (2, "lhu"), (4, "lw")):
        for lane in range(4):
            yield (f"{name}_lane{lane}",
                   f"pkt.{name} a0, {lane}(x0)\naddi a1, a0, 1\n" + end, {})
        yield f"{name}_end", f"pkt.{name} a0, {36-width}(x0)\n" + end, {}
        yield (f"{name}_past_end",
               SETUP + f"pkt.{name} a0, {37-width}(x0)\n" + STATUS + end, {"clear": True})
    yield ("shared_view", SETUP + """
        lw a0, 0(s1)
        pkt.valid a1
        pkt.len a2
        lw a3, 8(s1)
        pkt.lbu t0, 7(x0)
        lbu t1, 7(s0)
        pkt.lhu t2, 14(x0)
        lhu t3, 14(s0)
        pkt.lw t4, 20(x0)
        lw t5, 20(s0)
        pkt.lw t6, 3(x0)
        lb a4, 0(s0)
        lh a5, 2(s0)
        lbu a7, 35(s0)
        lbu a0, 36(s0)
        pkt.lbu a1, 35(x0)
        """ + STATUS + end, {})
    yield ("negative_local", SETUP + "pkt.lbu a0, -1(x0)\npkt.lbu a1, 1(x0)\n" + STATUS + end, {})
    yield ("negative_addend_valid", "li a0, 2048\npkt.lw t0, -2048(a0)\n" + end, {})
    yield ("positive_overflow", SETUP + "li t0, 0xffffffff\npkt.lbu a0, 1(t0)\n" + STATUS + end, {})
    yield ("end_sum_overflow", SETUP + "li t0, 0xffffffff\npkt.lw a0, 0(t0)\n" + STATUS + end, {})
    yield ("no_context_priority", SETUP + "pkt.valid a3\npkt.len a4\nlw a5, 8(s1)\n"
           "pkt.lw a0, -1(x0)\nlbu a1, 0(s0)\n" + STATUS + end, {"absent": True})
    yield ("empty_context", SETUP + "pkt.valid a1\npkt.len a2\npkt.lbu a0, 0(x0)\n"
           + STATUS + end, {"message": b""})
    yield ("last_byte_of_aperture", SETUP + "lbu a0, 2036(s0)\nlbu a1, 2047(s0)\npkt.lbu a2, 2036(x0)\n"
           + STATUS + end, {"message": MESSAGE + bytes(index & 255 for index in range(2001))})
    yield ("full_slot", SETUP + "lbu a0, 2047(s0)\npkt.lbu a1, 2047(x0)\n"
           "pkt.lw a2, 2045(x0)\n" + STATUS + end,
           {"message": bytes(index & 255 for index in range(2048)), "start_offset": 0})
    yield ("flush_wrong_path", "j take\npkt.lw a0, 0(x0)\ntake:\npkt.lw a1, 5(x0)\n" + end, {})
    yield ("data_error_older", "lw a0, 0(x0)\npkt.lw a1, 0(x0)\n" + end, {"bus": True})
    yield ("load_to_packet_dependency", SETUP + "li s2, 0xaaab6000\nli t0, 4\nsw t0, 0(s2)\nlw a2, 0(s2)\n"
           "pkt.lw a3, 1(a2)\naddi a4, a3, 7\n" + end, {})
    yield ("write_to_view", SETUP + "sw a0, 0(s0)\n" + end, {})
    yield ("subword_status", SETUP + "lbu a0, 4(s1)\n" + end, {})
    yield ("write_status", SETUP + "sw a0, 4(s1)\n" + end, {})
    yield ("misaligned_ordinary", SETUP + "lw a0, 1(s0)\n" + end, {})
    for name, mode in (("request_reset", "reset_req"), ("response_reset", "reset_rsp"),
                       ("sticky_reset", "reset_fault"), ("backend_rejection", "reject")):
        yield name, SETUP + "pkt.lbu a1, -1(x0)\npkt.lw a2, 4(x0)\n" + STATUS + end, {"mode": mode}
    for mode in ("stale_reply", "stale_context"):
        yield mode, "pkt.lw a0, 3(x0)\npkt.lw a1, 0(x0)\n" + end, {"mode": mode, "stale": 3}
    yield ("stale_ordinary", SETUP + "lbu a0, 3(s0)\n" + end,
           {"mode": "stale_reply", "stale": 0xaaab7003})
    for name, f3, rd, rs1, imm in (
        ("valid_with_rs1", 3, 10, 1, 0),
        ("len_with_imm", 4, 10, 0, 1),
        ("pop_with_rd", 5, 10, 0, 0),
        ("pop_before_release", 5, 0, 0, 0),
        ("send_with_rs1", 6, 0, 1, 0),
        ("send_before_queue", 6, 10, 0, 0),
        ("reserved", 7, 0, 0, 0),
    ):
        yield name, f".word {enc_i(imm, rs1, f3, rd, 0x0b):#x}\n" + end, {}


def run_case(name, program, options, seed):
    directory = OUT / f"{name}_{seed}"
    directory.mkdir(parents=True, exist_ok=True)
    image, packet, trace, requests, state, reference = (
        directory / leaf for leaf in ("insns.hex", "packet.hex", "dut.csv", "req.txt", "state.txt", "iss.csv")
    )
    executable = assemble(program)
    write_hex(image, executable.ljust(ITCM_BYTES, b"\0"), 0)
    message = options.get("message", MESSAGE)
    start_offset = options.get("start_offset", 11)
    backing = bytes([0xd7]) * start_offset + message
    packet.write_text("".join(f"{byte:02x}\n" for byte in backing.ljust(2048, b"\xb9")))
    command = [
        str(OUT / "Vtb_pkt_v1"), f"+IMAGE={image}", f"+PACKET={packet}", f"+TRACE={trace}",
        f"+REQUESTS={requests}", f"+STATE={state}", f"+LEN={len(message)}", f"+SEED={seed}",
        f"+MODE={options.get('mode', 'normal')}", f"+START_OFFSET={start_offset}",
        f"+CSR_EVENTS={directory / 'csr.csv'}",
    ]
    if options.get("absent"):
        command.append("+ABSENT")
    if options.get("clear"):
        command.append("+CLEAR")
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=10)
    (directory / "sim.log").write_text(result.stdout + result.stderr)
    if result.returncode:
        raise AssertionError(f"{name} seed={seed}: {result.stdout} {result.stderr}")

    memory = Mem()
    memory.bytes.update({RESET_PC + n: byte for n, byte in enumerate(executable)})
    iss_class = RejectingISS if options.get("mode") == "reject" else ISS
    iss = iss_class(memory, PacketWindow([] if options.get("absent") else [message]), packet_v1=True,
                    dmem_faults=[0] if options.get("bus") else [])
    rows = []
    expected_fault = (0, 0, 0, 0)
    for _ in range(200):
        try:
            row = iss.step()
        except CoreFault as error:
            expected_fault = (error.code, error.pc, error.inst, error.value)
            break
        if "stale" in options and iss.packet_requests:
            expected_fault = (5, row["pc"], row["inst"], options["stale"])
            iss.packet_read_fault = 5
            break
        rows.append(row)
        if iss.halted:
            break
    else:
        raise AssertionError("packet reference timed out")

    write_trace(reference, rows)
    if reference.read_text() != trace.read_text():
        raise AssertionError(f"{name} seed={seed}: retirement mismatch; see {directory}")
    observed_requests = [tuple(map(int, line.split())) for line in requests.read_text().splitlines()]
    if observed_requests != iss.packet_requests:
        raise AssertionError(f"{name}: backend requests {observed_requests} != {iss.packet_requests}")
    values = state.read_text().split()
    actual_fault = (int(values[0]), *(int(value, 16) for value in values[1:4]))
    if actual_fault != expected_fault:
        raise AssertionError(f"{name}: wrong core fault {actual_fault} != {expected_fault}")
    expected_status = int(iss.pkt.valid) | (8 if iss.packet_read_fault else 0)
    if (int(values[4]), int(values[5])) != (iss.packet_read_fault, expected_status):
        raise AssertionError(f"{name}: wrong sticky fault or status {values[4:]}")
    return len(observed_requests)


def main():
    runs = 0
    requests = 0
    for name, program, options in scenarios():
        for seed in SEEDS:
            requests += run_case(name, program, options, seed)
            runs += 1
        print(f"PASS pkt-v1 {name} ({len(SEEDS)} delays)", flush=True)
    print(f"PASS packet v1: {runs} RTL/reference comparisons and {requests} checked backend requests")


if __name__ == "__main__":
    main()
