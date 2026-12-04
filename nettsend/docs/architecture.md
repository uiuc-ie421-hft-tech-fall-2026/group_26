# NettSend architecture

See [CHANGELOG.md](CHANGELOG.md) for what landed and who it affects. This document is the contract for the in-order trading core under `nettsend/`. It does not target a Versal bitstream. `OOO_core/` is a throughput reference, not the trading core.

## Hierarchy

```
cpu
├── cpu_pipeline          (imem/dmem/pkt/CSR contracts)
└── memory_subsystem
    ├── icache_adapter
    ├── dcache_adapter
    ├── cache_ro_dm_prf_nb   (UFP_LINE_SIZE=32)
    ├── cache_nb_npp_4a
    ├── cache_arbiter
    └── cache_adapter_nb → dram_*
```

`rtl/cpu.sv` exposes `dram_*` and `pkt_*`. Instruction and data ports (`imem_*`, `dmem_*`) are internal between the pipeline and the adapters. Reset PC is `0xaaaaa000`. Packet window ports bypass the caches.

## Memory and packet contracts

| Port | Rule |
| ---- | ---- |
| imem | Hold `addr` + `rmask=0xF` until `resp`. Drop rmask in the resp cycle so the same address is not re-latched. On redirect, keep the outstanding request, drop that resp, then fetch the target. |
| dmem | MEM owns the request; hold until `resp` (≥1 cycle later). Adapter re-arms only after the bus goes idle. At most one outstanding op. |
| pkt  | Combinational window read; `pkt_pop` only on `ex_fire` of a valid `PKT.POP`. |

## What to measure

Compare three layers on the same message sequence:

1. Host software parse (`sw/tick_host`) — nanoseconds per message.
2. Cached core with ordinary loads (`sim/obj_bench/load.elf`) — cycles and retired instructions per message.
3. Cached core with `PKT.*` (`sim/obj_bench/custom.elf`) — cycles, instructions, and beat-to-`PKT.POP` latency.

Run `make bench` to generate `sim/obj_bench/latency_results.md` with minimum, p50, p99, maximum, and the first cold-cache sample. The checked-in [latency report](latency_results.md) records the earlier baseline. The version 1 TCM core and its packet ownership interface are covered by the [RTL contract](rtl_interface_v1.md).

Linux is a later comparison. RV32I cannot boot it. On a Versal part, Linux belongs on the ARM PS (control plane). This pipeline belongs in PL (data plane). That split is not implemented here.

The tick path is Ethernet, IPv4, and UDP. Network headers are big-endian; RISC-V registers are little-endian. Packet ops swap byte order when they write a register.

## Packet-window ISA

Custom-0 opcode `7'b0001011` (`op_b_pkt`). I-type; `rs1 + imm` is a byte offset into the current frame. The window returns four sequential bytes in `pkt_rdata`, with the byte at the offset in `pkt_rdata[7:0]`.

| funct3 | mnemonic    | rd                                    |
| ------ | ----------- | ------------------------------------- |
| 000    | `PKT.LB`    | zero-extended byte                    |
| 001    | `PKT.LH`    | zero-extended big-endian halfword     |
| 010    | `PKT.LW`    | big-endian word                       |
| 011    | `PKT.VALID` | 1 when a frame is waiting             |
| 100    | `PKT.LEN`   | frame length in bytes                 |
| 101    | `PKT.POP`   | retires the frame; writes no register |

`sw/pkt.h` selects the implementation. Without `SPOT_PKT_ISA`, helpers index a packet image in memory. With `SPOT_PKT_ISA`, they assemble `.insn i 0x0B, ...`. The host build never defines `SPOT_PKT_ISA`.

Top-level `pkt_*` ports: `pkt_valid`, `pkt_len`, `pkt_addr`, `pkt_rdata`, `pkt_pop`.

## Counters (CSR subset)

Only `csrrs rd, csr, x0` (funct3 `010`, rs1 = 0) is decoded:

| CSR    | Mnemonic   | Meaning                                      |
| ------ | ---------- | -------------------------------------------- |
| `0xC00`| `rdcycle`  | low 32 bits of a free-running cycle counter  |
| `0xC80`| `rdcycleh` | high 32 bits                                 |
| `0xC02`| `rdinstret`| low 32 bits of retired-instruction counter   |
| `0xC82`| `rdinstreth` | high 32 bits                               |

Other SYSTEM encodings are nops. No traps. Cycle values are timing-dependent; the ISS marks them tainted for commit-trace compare. Instret is exact.

## Mailbox

`sw/link.ld` places a fixed `.mailbox` region at `0xaaaae000`. Software writes per-message cycle and instret deltas, then the final book. The bench testbench snoops committed stores to that region (dirty D-cache lines may never reach DRAM).

## Shared fixture

`tests/fixtures/build_frame.py` is the source of truth. It emits:

- A multi-message sequence (~32 Ethernet/IPv4/UDP frames) as `frames.bin` (u16 length + bytes per frame).
- The legacy single-frame `add_order.bin` / `add_order.hex`.
- `sw/frame_data.h` with `FRAME_COUNT`, frame tables, and expected final best bid / ask.

Message types in the UDP payload: `A` (add: side, price, qty) and `D` (delete: side, price). Offsets into each frame:

| offset | field |
| ------ | ----- |
| 12 | EtherType `0x0800` |
| 23 | IPv4 protocol 17 (UDP) |
| 42 | message type (`A` or `D`) |
| 43 | side, `0` bid / `1` ask |
| 44 | price, big-endian int32 |
| 48 | quantity, big-endian int32 (add only) |

## How to run

Run from `nettsend/`. Need Python 3, Homebrew LLVM and LLD. Override with `LLVM_PREFIX` / `LLD_PREFIX`. Verilator is required for RTL tests.

- `make all` — tools, fixtures, host, ELFs, smoke test.
- `make check` — regenerate check + `./sw/tick_host`.
- `make sim` — `tb_top` smoke (`PASS price 10000`).
- `make test-pipeline` / `test-icache` / `test-dcache` / `test-integration` — unit and ISS suites.
- `make bench` — runs the cached frame benchmark across seeds and writes `sim/obj_bench/latency_results.md`.
- `make test-ownership` — checks the version 1 packet store and descriptor queue with direct injection and both TCM ELFs.
- `make test` — all of the above.
- `make fixtures` / `make host` / `make riscv` / `make clean` — as named.

## Code map

- `rtl/cpu.sv`, `rtl/cpu_pipeline.sv`, `rtl/regfile.sv`, `rtl/pkg/types.sv` — top and in-order core.
- `rtl/memory/` — adapters and subsystem wrapping OoO cache RTL.
- `sw/tick.c`, `sw/pkt.h`, `sw/start.S`, `sw/link.ld` — workload and mailbox.
- `sim/pkt_axis_feeder.sv` — N-frame AXI-Stream window (`DEPTH` parameter).
- `sim/tb_bench.sv` — ELF + AXIS + mailbox snoop + latency CSV.
- `tools/rv32i_iss.py`, `tools/latency_report.py`, `tools/asm2hex.py`, `tools/elf2hex.py`.
