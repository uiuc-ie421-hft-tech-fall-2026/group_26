# NettSend architecture

This document covers the cached simulation path under `nettsend/`. See the [changelog](CHANGELOG.md), the [core contract](core_contract.md) for current CPU behavior, and the [U55C bring-up guide](u55c_bringup.md) for the local-memory FPGA path.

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

1. Host software parse (`sim/obj_bench/tick_host`) — nanoseconds per message.
2. In-order core with ordinary loads (`sim/obj_bench/tick.elf`) — cycles and retired instructions per message.
3. Same program with `PKT.*` (`sim/obj_bench/tick_pkt.elf`) — cycles, instructions, and beat-to-`PKT.POP` latency.

Report minimum, p50, p99, and maximum. The first message is called out as cold-cache. Run with `make bench`; results land in [latency_results.md](latency_results.md).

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

The benchmark uses the read-only counter instructions below. The [core contract](core_contract.md) defines the supported encodings and fault behavior.

| CSR    | Mnemonic   | Meaning                                      |
| ------ | ---------- | -------------------------------------------- |
| `0xC00`| `rdcycle`  | low 32 bits of a free-running cycle counter  |
| `0xC80`| `rdcycleh` | high 32 bits                                 |
| `0xC02`| `rdinstret`| low 32 bits of retired-instruction counter   |
| `0xC82`| `rdinstreth` | high 32 bits                               |

The testbench independently counts cycles and retirements. It passes those CSR samples to the ISS for the exact trace comparison.

## Mailbox

`sw/bench_link.ld` places a fixed `.mailbox` region at `0xaaaae000`. Software writes per-message cycle and instret deltas, then the final book. The bench testbench snoops committed stores to that region (dirty D-cache lines may never reach DRAM).

## Shared fixture

`tests/fixtures/build_frame.py` emits the single-frame `add_order.bin` and `add_order.hex` fixtures and `sw/frame_data.h`. The cached benchmark uses `tests/fixtures/build_bench_frames.py` to verify the checked-in 32-frame sequence in `frames.bin` and generate its own C header in `sim/obj_bench/`.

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
- `make bench` — runs both cached firmware builds across ten seeds and writes `docs/latency_results.md`. Set `BENCH_REPORT` to choose another output file.
- `make test` — runs the RTL and firmware regressions, including the cached benchmark.
- `make fixtures` / `make host` / `make riscv` / `make clean` — as named.

## Code map

- `rtl/cpu.sv`, `rtl/cpu_pipeline.sv`, `rtl/regfile.sv`, `rtl/pkg/types.sv` — top and in-order core.
- `rtl/memory/` — adapters and subsystem wrapping OoO cache RTL.
- `sw/bench_tick.c` and `sw/bench_link.ld` — benchmark workload and mailbox. The shared packet helpers and startup code are in `sw/pkt.h` and `sw/start.S`.
- `sim/pkt_axis_feeder.sv` — N-frame AXI-Stream window (`DEPTH` parameter).
- `sim/tb_bench.sv` — ELF + AXIS + mailbox snoop + latency CSV.
- `tools/rv32i_iss.py`, `tools/latency_report.py`, `tools/asm2hex.py`, `tools/elf2hex.py`.
