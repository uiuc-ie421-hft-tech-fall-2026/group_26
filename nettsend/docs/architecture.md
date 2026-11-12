# NettSend architecture

See [CHANGELOG.md](CHANGELOG.md) for what landed and who it affects. The active RTL plan is [ethanrtl.md](ethanrtl.md); the implemented core contract is [core_contract.md](core_contract.md). This document is the contract for the in-order trading core under `nettsend/`. It does not target a Versal bitstream. `OOO_core/` is a throughput reference, not the trading core.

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

`rtl/cpu.sv` exposes `dram_*`, `pkt_*`, plus `halted` / `fault_*` / counter / `trace` / `events`. Instruction and data ports (`imem_*`, `dmem_*`) are internal. Reset PC is `0xaaaaa000`. Packet window ports bypass the caches. A future TCM system wrapper (Ethan's chunk 2) is selectable beside this hierarchy; it is not in RTL yet.

## Memory maps

### Cache / unified map (`sw/link.ld`)

| Region | Base | Size | Contents |
| ------ | ---- | ---- | -------- |
| ram | `0xAAAAA000` | 52 KiB | `.text`, `.rodata`, `.data`, `.bss`, stack |
| `.rx_frames` | `0xAAAAD000` | 4 KiB | loader-filled frame image (NOLOAD) |
| `.mailbox` | `0xAAAAE000` | 4 KiB | scoreboard mailbox (NOLOAD) |

### TCM map proposal (`sw/link_tcm.ld`) — for Ethan's `test-elf`

| Region | Base | Size | Contents |
| ------ | ---- | ---- | -------- |
| I-TCM | `0xAAAAA000` | 16 KiB | `.text` |
| D-TCM | `0xAAAAE000` | 16 KiB | `.rodata`, `.data`, `.bss` |
| `.rx_frames` | `0xAAAB2000` | 4 KiB | runtime frames |
| `.mailbox` | `0xAAAB3000` | 1 KiB | mailbox |
| stack | top `0xAAAB6000` | rest of 32 KiB D budget | |

Symbols `_rx_frames_start`, `_mailbox_start`, `_stack_top` are exported. `sw/tick_tcm.map.txt` is produced by `llvm-nm` on `tick_tcm.elf`.

### `.rx_frames` image format

Loader-filled, not compiled into `.rodata`:

1. `u32` LE frame count
2. Repeated `frames.bin` records: `u16` LE length + that many bytes

`tools/elf2hex.py --frames frames.bin --rx-addr <base>` builds this. The memory-load path walks it with `pkt_reset_frames` / `pkt_next_frame` in `sw/pkt.h`.

## Memory and packet contracts

| Port | Rule |
| ---- | ---- |
| imem | Hold `addr` + `rmask=0xF` until `resp`. Drop rmask in the resp cycle so the same address is not re-latched. On redirect, keep the outstanding request, drop that resp, then fetch the target. |
| dmem | MEM owns the request; hold until `resp` (≥1 cycle later). Adapter re-arms only after the bus goes idle. At most one outstanding op. |
| pkt  | Combinational window read; `pkt_pop` only on `ex_fire` of a valid `PKT.POP`. |

## What to measure

Compare three layers on the same message sequence:

1. Host software parse (`sw/tick_host`) — nanoseconds per message.
2. In-order core with ordinary loads (`sw/tick.elf`) — cycles and retired instructions per message.
3. Same program with `PKT.*` (`sw/tick_pkt.elf`) — cycles, instructions, and beat-to-`PKT.POP` latency.

Report minimum, p50, p99, and maximum. The first message is called out as cold-cache. Run with `make bench`; results land in [latency_results.md](latency_results.md).

CSR reads are serialized behind older MEM/WB work ([core_contract.md](core_contract.md)). `mailbox.overhead_cycles` is a back-to-back `rdcycle` pair measured once so consumers can subtract CSR sampling overhead from region totals.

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

`sw/pkt.h` selects the implementation. Without `SPOT_PKT_ISA`, helpers walk `.rx_frames`. With `SPOT_PKT_ISA`, they assemble `.insn i 0x0B, ...`. The host build never defines `SPOT_PKT_ISA`.

## Counters (CSR subset)

See [core_contract.md](core_contract.md) for the authoritative rules (serialization, accepted encodings, faults). The four counter CSRs are `0xC00`/`0xC80` (cycle) and `0xC02`/`0xC82` (instret).

## Mailbox

Fixed `.mailbox` region (cache map `0xAAAAE000`; TCM map `0xAAAB3000`). Layout:

| Offset | Field |
| ------ | ----- |
| 0 | `magic` (`NSMB` = `0x4E534D42`) |
| 4 | `frame_count` |
| 8 | `best_bid` |
| 12 | `best_ask` |
| 16 | `total_cycles` |
| 20 | `total_instret` |
| 24 | `flags` (`EMPTY_BID=1`, `EMPTY_ASK=2`, `BOTH_SIDES=4`) |
| 28 | `dropped` (full-table inserts) |
| 32 | `missing_deletes` |
| 36 | `overhead_cycles` |
| 40+ | `per_msg[i].{cycles,instret}` (8 bytes each, `MAX_FRAMES=64`) |

The bench snoops committed stores via `trace` (dirty D-cache lines may never reach DRAM). Empty bid → `0`; empty ask → `0` + `EMPTY_ASK`. Spread (`ask - bid`) is only computed when both sides are non-empty.

## Shared fixture

`tests/fixtures/build_frame.py` is the source of truth. It emits:

- Default sequence as `frames.bin` (u16 length + bytes per frame).
- Named edge sequences under `tests/fixtures/edges/` (`empty_ask`, `empty_bid`, `missing_delete`, `full_table`, `bid_only`).
- Legacy `add_order.bin` / `add_order.hex`.
- `sw/frame_data.h` with constants only (`FRAME_COUNT`, `MAX_FRAMES`, offsets, expected book). No compiled-in frame bytes.

Host oracle: `make test-host` runs `tests/test_tick_host.py` against the Python reference model.

## How to run

Run from `nettsend/`. Need Python 3, Homebrew LLVM and LLD. Override with `LLVM_PREFIX` / `LLD_PREFIX`. Verilator is required for RTL tests.

- `make all` — tools, fixtures, host, ELFs, smoke test.
- `make check` — fixture check + `./sw/tick_host`.
- `make test-host` — host oracle vs edge sequences.
- `make sim` — `tb_top` smoke (`PASS price 10000`).
- `make test-pipeline` / `test-icache` / `test-dcache` / `test-integration` / `test-core-contract` — unit and ISS suites.
- `make bench` — layers 2 and 3 on the cached core across seeds; writes `docs/latency_results.md`.
- `make test` — all of the above including `bench` and `test-host`.
- `make riscv` — cache + TCM ELFs/hex, disassembly gate, `tick_tcm.map.txt`.

### Ethan handoff (`test-elf` loader)

```bash
make sw/tick_tcm.hex
# produces:
#   sw/tick_tcm.hex              (merged sparse)
#   sw/tick_tcm_itcm.hex         (I-TCM)
#   sw/tick_tcm_dtcm.hex         (D-TCM data)
#   sw/tick_tcm_rx_frames.hex    (runtime frames at 0xaaab2000)
#   sw/tick_tcm_mailbox.hex
#   sw/tick_tcm.map.txt          (nm symbols)
```

Exact `elf2hex` invocation is in the Makefile `sw/tick_tcm.hex` rule (`--split` + `--frames` + `TCM_REGIONS`).

## Code map

- `rtl/cpu.sv`, `rtl/cpu_pipeline.sv`, `rtl/regfile.sv`, `rtl/pkg/types.sv` — top and in-order core.
- `rtl/memory/` — adapters and subsystem wrapping OoO cache RTL.
- `sw/tick.c`, `sw/pkt.h`, `sw/start.S`, `sw/link.ld`, `sw/link_tcm.ld` — workload, maps, mailbox.
- `sim/pkt_axis_feeder.sv` — N-frame AXI-Stream window (`DEPTH` parameter).
- `sim/tb_bench.sv` — ELF + AXIS + mailbox snoop + latency CSV.
- `tools/rv32i_iss.py`, `tools/latency_report.py`, `tools/elf2hex.py`, `tools/check_disasm.py`.
