# Core completion, counters, and faults (chunk 1)

Implemented in `rtl/cpu_pipeline.sv`; exported through `rtl/cpu.sv`. The memory and packet datapaths retain their existing blocking/legacy behavior. This document specifies the implemented core contract, separately from the future message-relative [version 1 network interface](rtl_interface_v1.md).

## Retirement and stalls

An instruction retires on a rising edge where `trace.valid` / internal `commit` is high. A valid MEM result advances to WB once; WB becomes a bubble when there is no new result. There is no WB backpressure in this implementation. A held memory request must not keep retiring the prior WB instruction.

`trace.order` is a contiguous 64-bit dynamic instruction number starting at zero after reset. Branch redirects discard younger decode/skid work and reset the fetch numbering to the next architectural instruction. Repeated execution of the same PC is a new dynamic instruction with a new order number.

Stage identity, PC, immediate, and outstanding memory request remain stable while held. Resolved source operands are retained through the existing forwarding/held-operand refresh path so a producer passing WB during a stall is not lost. Hazard checks consider actual source-register use, not immediate/CSR bits that happen to match a register number.

Assertions check contiguous retirement, stable held instruction/memory/fetch identity, redirect squash, no effects during reset, and no younger execution after a fault. Testbench scoreboards independently correlate actual memory/packet completion events with their later retirement.

## Counter CSR subset

Both counters are 64-bit and reset to zero in the normal configuration. At each non-reset rising edge:

- `cycle_count` increments by one, including memory/fetch stalls, fault draining, and halted cycles.
- `instret_count` increments only if an instruction retires. Faulting and flushed instructions do not count.

Counters wrap modulo 2^64. `CYCLE_RESET_VALUE` and `INSTRET_RESET_VALUE` parameters default to zero; the regression uses nonzero reset configurations to cross the 32-bit boundary without simulating billions of cycles. Production should retain the default reset values.

| CSR | Pseudoinstruction | Returned half |
| --- | --- | --- |
| `0xC00` | `rdcycle` | Cycle bits 31:0 |
| `0xC80` | `rdcycleh` | Cycle bits 63:32 |
| `0xC02` | `rdinstret` | Retired-instruction bits 31:0 |
| `0xC82` | `rdinstreth` | Retired-instruction bits 63:32 |

The accepted encodings are CSRRS/CSRRC with rs1=x0 and CSRRSI/CSRRCI with immediate=0. Reads with rd=x0 still execute and retire but perform no register write. CSRRW/CSRRWI always attempt a write, even with a zero source; CSRRS/CSRRC with a nonzero register index also attempt a write even when that register contains zero. All writes and unsupported CSR addresses fault visibly.

Counter reads drain older MEM/WB work before sampling in EX. Their snapshot includes every older retirement and excludes the current CSR instruction. The sampled value then uses normal forwarding/writeback. CSR serialization adds measurement overhead, so cycle-region measurements must state their boundaries and overhead.

Reading two halves is not atomic. Use the usual high/low/high retry when a coherent 64-bit value is needed across rollover. The instruction-retirement counter can also change between its reads because the reads themselves retire.

Compiler flags remain `-march=rv32i_zicsr -mabi=ilp32`. This core implements the four counter CSRs above, not TIME/TIMEH, performance-monitor counters, privileged trap CSRs, or a complete Zicntr platform. It does not advertise `_zicntr` in the build flags.

The CSR access and pre-instruction snapshot rules follow the official [Zicsr specification](https://docs.riscv.org/reference/isa/v20260120/unpriv/zicsr.html). Counter widths/half reads are described in the [counter specification](https://docs.riscv.org/reference/isa/v20260120/unpriv/counters.html); only the documented subset is implemented here.

## Visible fault and halt interface

The pipeline exports `halted`, `fault_code[2:0]`, `fault_pc`, `fault_inst`, and `fault_value`. Code values reuse the generated version 1 fault constants.

| Code | Meaning | fault_value |
| --- | --- | --- |
| 0 | No fault | Zero after reset |
| 1 | Unsupported/reserved instruction or invalid packet operands | Instruction word |
| 2 | Unsupported CSR address or attempted CSR write | Zero-extended 12-bit CSR address |
| 3 | Misaligned load/store or taken branch/jump target | Effective byte address/target |
| 4 | Instruction/data bus error | Faulting fetch/data byte address |

Other generated codes are reserved for future internal faults. The faulting instruction does not retire, write a register, issue a packet effect, or issue a misaligned memory transaction. A taken JALR clears target bit 0 before checking the four-byte instruction alignment. A not-taken branch does not fault for an unused misaligned target.

On a fault, younger work is squashed and older successful MEM/WB work drains. `halted` becomes high after that drain, and the fault metadata remains sticky until reset. A data response error takes precedence over a younger EX fault. Software must not interpret provisional metadata as a completed halt until `halted` is high.

This is an explicit halt policy, not a privileged trap implementation. ECALL, EBREAK, MRET, interrupt handling, and trap recovery are not implemented; ECALL/EBREAK fault rather than being treated as successful retirement. Simulator test programs terminate on an observed retired `jal x0,0`, not an architectural EBREAK shortcut.

The pipeline accepts `imem_error` and `dmem_error`, sampled only with the corresponding response. An error responder must guarantee that an errored store has no write effect. A wrong-path fetch response, including its error, is discarded. An outstanding fetch remains held until its response is drained even after a fault; no new fetch is launched. Reset must cancel both CPU and memory-side transactions together.

The current cache wrapper has no error-reporting memory interface, so `cpu.sv` explicitly ties both pipeline error inputs low. Direct pipeline tests inject bus errors through a responder that honors the no-write-on-error rule. Future TCM/bus integration must connect actual error responses rather than infer address protection from these tests.

## Implemented encoding policy

Validate complete funct3/funct7 encodings for arithmetic, shifts, branches, JALR, loads, and stores. Reject unsupported M/C/privileged instructions and reserved encodings instead of silently leaving a destination unchanged. Byte memory accesses are permitted at any address; halfwords require two-byte alignment and words require four-byte alignment.

Normal FENCE (funct3=0, fm=0, rs1=rd=x0) conservatively drains older work. FENCE.I and other unsupported forms fault. The six legacy packet operations remain frame-relative/combinational; VALID/LEN/POP require rs1=x0 and imm=0, and POP requires rd=x0. SEND and reserved packet funct3 values fault until their implementation chunks. This does not implement the version 1 packet bounds/handshake contract early.

## Observability and independent verification

`core_trace_t` in `rtl/pkg/types.sv` exports retirement identity, PC/next PC/instruction, register write, completed memory access, actual packet read/release, packet offset, and ticket-enqueue indication. Data for an absent register write is zero, including x0 destinations. `core_events_t` exports completion-time memory/packet events and CSR sample identity/address. Ticket enqueue is explicitly zero until TX exists. Consumers must qualify payloads with the relevant valid/event bit.

Packet flags in the retirement trace are saved from actual execute-time pulses and carried through MEM/WB. They are no longer synthesized by the testbench from instruction bits. The checker queues the completion identities and matches them against retirement, detecting missing, duplicated, or fabricated effects.

`sim/core_checker.sv` independently counts clock edges and retirement events and checks both counters every cycle. At each actual CSR sample it records those independent counts, never the DUT's returned CSR value. The Python ISS uses the independently counted clock timestamps for cycle reads and derives INSTRET from its own executed-instruction count. It compares runtime trace/register/memory state and fault metadata.

Run `make lint-core`, `make test-core-contract`, and `make test`. See [chunk1_verification.md](chunk1_verification.md) for the final coverage, evidence, and limits.
