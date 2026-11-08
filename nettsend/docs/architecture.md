# SpOT host framework

This tree is the shared host-side starting point for the network-native in-order RISC-V design. It does not target a Versal bitstream. `OOO_core/` stays a throughput reference and is not the trading core.

The in-order core is the finished ECE 411 pipeline: `rtl/cpu.sv`, `rtl/regfile.sv`, and `rtl/pkg/types.sv`. Fetch, decode, execute, memory, and writeback, including forwarding, load-use stalls, and branches, are already in that module. Reset PC is `0xaaaaa000`. Instruction and data ports stay `imem_*` and `dmem_*`.

## What to measure

A single Linux-versus-custom-ISA number mixes the operating system, caches, privilege mode, and the instruction set. Compare three layers on the same message:

1. Software parse of a packet image in memory. This runs on the host today and is the bare-metal program in `sw/`.
2. The same program on this in-order core, using ordinary loads from memory.
3. The same program with packet-window instructions, so the only change is that header fields come from the packet window instead of `dmem_rdata`.

Linux is a later comparison. RV32I cannot boot it. On a Versal part, Linux belongs on the ARM processing system (control plane). This pipeline belongs in programmable logic (data plane). The NoC should keep market-data beats off the DRAM path the OS uses. That split is not implemented here.

Report minimum, p99, and maximum cycles from the first packet beat to the decision, plus instructions per message. Area and timing come after there is a board flow.

The tick path is Ethernet, IPv4, and UDP. Nasdaq ITCH and CME MDP 3.0 arrive as UDP. TCP is order entry or the control plane, not the first packet-window operation. Network headers are big-endian. RISC-V registers are little-endian. The packet ops swap byte order when they write a register.

## Packet-window ISA

Custom-0 opcode `7'b0001011` (`op_b_pkt`). I-type, `imm(rs1)` is a byte offset into the current frame. `rs1 + imm` is the offset. The window returns four sequential bytes in `pkt_rdata`, with the byte at the offset in `pkt_rdata[7:0]`.

| funct3 | mnemonic   | rd                                      |
| ------ | ---------- | --------------------------------------- |
| 000    | `PKT.LB`   | zero-extended byte                      |
| 001    | `PKT.LH`   | zero-extended big-endian halfword       |
| 010    | `PKT.LW`   | big-endian word                         |
| 011    | `PKT.VALID`| 1 when a frame is waiting               |
| 100    | `PKT.LEN`  | frame length in bytes                   |
| 101    | `PKT.POP`  | retires the frame; writes no register   |

`sw/pkt.h` selects the implementation. Without `SPOT_PKT_ISA`, the helpers load a packet image from memory. With `SPOT_PKT_ISA`, they assemble `.insn i 0x0B, funct3, rd, rs1, imm`. The host build never defines `SPOT_PKT_ISA`, so it does not execute those opcodes.

CPU ports beside `imem_*` and `dmem_*`:

- `pkt_valid`, `pkt_len` — current frame
- `pkt_addr` — byte offset requested by execute
- `pkt_rdata` — four bytes starting at that offset
- `pkt_pop` — one-cycle pop while a `PKT.POP` is in execute and the pipeline is not stalled

Decode handles `op_b_pkt` in the existing opcode case. Execute writes the window result into `alu_result` the way an ALU operation does, so writeback and forwarding stay on the existing path. These ops do not assert `dmem` read or write, and they do not wait on `dmem_resp`.

`sim/pkt_axis_feeder.sv` accepts one AXI-Stream frame and serves that window. `sim/tb_top.sv` clocks the feeder and `cpu`.

## Shared fixture

`tests/fixtures/build_frame.py` is the source of truth for one Ethernet + IPv4 + UDP frame whose payload is a simplified ITCH Add Order. The script writes `add_order.bin`, `add_order.hex`, and `sw/frame_data.h`.

| offset | field |
| ------ | ----- |
| 12 | EtherType `0x0800` |
| 23 | IPv4 protocol 17 (UDP) |
| 42 | message type `A` |
| 43 | side, `0` bid / `1` ask |
| 44 | price, big-endian int32 |
| 48 | quantity, big-endian int32 |

The checked-in message is a bid at price 10000 for quantity 100. `sw/tick.c` parses those fields and updates the order-book kernel. The host binary prints the book result. It also times 10000 repeats of parse plus book update and prints nanoseconds per message. The RV32I ELF times one pass with `rdcycle`.

## How to run

Run these from `spot/`. You need Python 3, plus Homebrew LLVM and LLD. The Makefile looks for them at `/opt/homebrew/opt/llvm` and `/opt/homebrew/opt/lld` (or the `/usr/local/opt` equivalents). Override that with `LLVM_PREFIX` and `LLD_PREFIX`. Verilator is optional. `make tools` prints the compiler it found and says when Verilator is missing. `make sim` then skips instead of failing.

- `make all` — tool check, regenerate the fixture, host binary, both RV32I ELFs, and the Verilator smoke test.
- `make check` — confirm `add_order.bin` matches the generator, then run `./sw/tick_host`. A good run prints `side 0`, `price 10000`, `quantity 100`, `best_bid 10000`, and `ns_per_message`.
- `make sim` — build and run `sim/obj/Vtb_top`. A good run prints `PASS price 10000`.
- `make host` — host binary only (`sw/tick_host`).
- `make riscv` — `sw/tick.elf`, `sw/tick_pkt.elf`, and `sw/tick.bin`.
- `make fixtures` — regenerate `add_order.bin`, `add_order.hex`, and `sw/frame_data.h`.
- `make clean` — remove the host binary, the ELFs, the bin, and `sim/obj/`.

`sw/tick_pkt.elf` is the same program assembled with `-DSPOT_PKT_ISA`. The host binary never defines that flag, so it does not execute `PKT.*`.

## Code map

- `sw/tick.c` — parser and order book. `sw/pkt.h` switches memory loads and `.insn` packet ops. `sw/start.S` and `sw/link.ld` place the bare-metal ELF at `0xaaaaa000` and zero BSS.
- `tests/fixtures/build_frame.py` — writes `add_order.bin`, `add_order.hex`, and `sw/frame_data.h`.
- `rtl/cpu.sv`, `rtl/regfile.sv`, `rtl/pkg/types.sv` — in-order core and `op_b_pkt`.
- `sim/pkt_axis_feeder.sv` and `sim/tb_top.sv` — one-frame stream and the price-store smoke test.
