# NettSend changelog

Newest entry first. Read this before rebasing onto `cpu_pipeline.sv`, `cpu.sv`, `pkt_axis_feeder.sv`, or `build_frame.py`.

## Chunk 2 software half + bench restore

### What changed

- **Bench restore:** `sim/tb_bench.sv` reconnects every `cpu` port (`halted`, `fault_*`, counters, `trace`, `events`), snoops the mailbox from `trace`, dumps commit CSV from `trace.valid`, and includes `core_checker` CSR event logs. `make bench` is back in `make test`.
- **Book semantics:** empty bid → 0; empty ask → 0 + flag; spread only when both sides present; `dropped` / `missing_deletes` counters; `overhead_cycles` from back-to-back `rdcycle`; `LEVELS=16`; mailbox header is 40 bytes then `per_msg[MAX_FRAMES]`.
- **Runtime frames:** `frame_data.h` is constants only. Loader fills `.rx_frames` (`u32` count + `frames.bin`). `pkt.h` walks it with `pkt_next_frame`. Host `fopen`s `frames.bin`.
- **Host oracle:** named edge sequences under `tests/fixtures/edges/`; `tests/test_tick_host.py` / `make test-host`.
- **TCM map:** `sw/link_tcm.ld`, `tick_tcm.elf` / `tick_pkt_tcm.elf`, `sw/tick_tcm.map.txt`, completion magic rewrite in `start.S`.
- **elf2hex:** sparse multi-`@` output, BSS `p_memsz`, `--region`, `--split`, `--frames` / `--rx-addr`; unit tests in `test_build.py`. Disassembly gate via `tools/check_disasm.py`.

### Interface or contract changes

| Item | Detail |
| ---- | ------ |
| Cache map | ram 52K + `.rx_frames` `@0xaaaad000` + mailbox `@0xaaaae000` |
| TCM map | I 16K `@0xaaaaa000`; D from `@0xaaaae000`; rx `@0xaaab2000`; mailbox `@0xaaab3000`; stack top `@0xaaab6000` |
| Mailbox | New `flags` / `dropped` / `missing_deletes` / `overhead_cycles`; `per_msg` at offset 40 |
| Fixture header | No `all_frame_bytes`; runtime load only |

### How to verify

```bash
cd nettsend
make fixtures host test-host
make riscv                # includes tick_tcm.* and disasm gate
make bench                # → docs/latency_results.md, PASS bench
make test
```

### Ethan handoff

```bash
make sw/tick_tcm.hex
# Load sw/tick_tcm_itcm.hex + sw/tick_tcm_dtcm.hex + sw/tick_tcm_rx_frames.hex
# (or the merged sw/tick_tcm.hex). Symbols in sw/tick_tcm.map.txt:
#   _start, _rx_frames_start, _mailbox_start, _stack_top
```

### Known limits

- TCM RTL / `test-elf` testbench are still Ethan's chunk 2.
- Beat-to-pop still includes AXIS queueing when the feeder is filled ahead of the CPU.
- Bare RV32I: no soft-div; do not add `/` on the device path.

### Who is affected

- **Ethan:** consume `tick_tcm.hex` / `--split` outputs and `tick_tcm.map.txt` for `test-elf`. Do not reintroduce compiled-in frame tables.
- **Daniel:** bench now uses `trace` + `core_checker`; UVM remains independent.
- **Constantine:** `build_frame.py` emits edge bins; `--check` rejects embedded frame bytes in the header.
- **Sreeram:** owns scoreboard, loader, and these docs.

---

## Three-layer latency scoreboard

### What changed

- **CSR subset** in `rtl/cpu_pipeline.sv` / `rtl/pkg/types.sv`: free-running `cycle` / `instret` counters; decode `csrrs rd, csr, x0` for `0xC00`/`0xC80` (cycle) and `0xC02`/`0xC82` (instret). Other SYSTEM encodings are nops (no traps).
- **ISS** (`tools/rv32i_iss.py`): same CSRs; cycle-derived values are tainted; compare skips tainted / CSR absolute `rd_wdata` and store data; `--frames` reads `frames.bin`; `jal x0` matches DUT monitor (`rd_wdata=0`).
- **Asm**: `tests/asm/csr_counters.s` in `test-pipeline` / `test-integration`.
- **Fixture**: `tests/fixtures/build_frame.py` emits ~32 A/D messages → `frames.bin`, legacy `add_order.*`, and `sw/frame_data.h` (`FRAME_COUNT`, `frames[]`, expected best bid/ask). `--check` recomputes the book in Python.
- **Software**: `sw/tick.c` loops messages; layer 2 loads through `pkt.h` frame pointers; layer 3 spins on `pkt_valid` / `PKT.*` / `pkt_pop`; delete handling; per-message `rdcycle`/`rdinstret` deltas into `.mailbox` at `ORIGIN+0xE000` (`sw/link.ld`). Host build prints ns per message.
- **Feeder**: `sim/pkt_axis_feeder.sv` parameterized `DEPTH` N-frame FIFO; `DEPTH=1` keeps `tb_top` smoke unchanged.
- **Bench**: `sim/tb_bench.sv` (ELF hex load, AXIS driver, mailbox snoop via `monitor_*`, beat-to-`PKT.POP`, stats + commit CSV). `tools/latency_report.py` aggregates min/p50/p99/max. `make bench` runs 10 DRAM seeds, masked ISS compare on both ELFs, writes `docs/latency_results.md`.
- **Docs**: `architecture.md` / `roadmap.md` describe the cached hierarchy, contracts, CSR/mailbox/fixture, and `make bench`.

### Interface or contract changes

| Item | Detail |
| ---- | ------ |
| Ports | Unchanged at `cpu` top (`dram_*`, `pkt_*`). |
| CSRs | Read-only `cycle` / `instret` via `csrrs rd, csr, x0` only. |
| Fixture | `frames.bin` = repeated `(u16 LE length, bytes)`. |
| Mailbox | Fixed VA `0xaaaae000`; snooped on commit (dirty D$ may never hit DRAM). |
| Feeder | `DEPTH` parameter; `s_axis_tready` low only when full; `pkt_pop` advances head. |

### How to verify

```bash
cd nettsend
make fixtures
make test-pipeline    # includes csr_counters.s
make test-integration
make bench            # → docs/latency_results.md, PASS bench
make test             # sim + test-* + bench
```

Expect `PASS` lines from each suite, book `best_bid=10005 best_ask=10010`, and ISS `PASS N instructions` for both ELFs.

### Known limits

- No traps / full CSR file; absolute `cycle` values differ ISS vs DUT (masked).
- Beat-to-pop includes AXIS queueing when the feeder is filled ahead of the CPU.
- Single outstanding dmem; cache RTL under `archive/OOO_core/` untouched.
- `make bench` is the scoreboard only — not a board or MAC bring-up.

### Who is affected

- **Daniel**: rebase before editing `cpu_pipeline.sv` / `types.sv` (CSR decode + counters in EX).
- **Ethan**: `pkt_axis_feeder` now has `DEPTH` and multi-frame FIFO semantics; `DEPTH=1` preserves old smoke.
- **Constantine**: `build_frame.py` is multi-message; consumers must use `frames.bin` / `frame_data.h`, not a single add-only frame.
- **Sreeram**: owns `make bench`, `latency_report.py`, and these docs.

---

## Cache integration (`0566d1f` / `3085fda`)

Recorded after the fact — the team never got a writeup when this landed. Tree was still under `spot/` in those commits; paths below use current `nettsend/`.

### What changed

- `rtl/cpu.sv` is `cpu_pipeline` + `memory_subsystem`. Top ports are `dram_*` + `pkt_*`; `imem_*` / `dmem_*` are internal.
- Pipeline rewrite: valid bits, MEM owns dmem, fetch skid + drop-on-redirect, `pkt_pop` only on EX fire, commit tied to `mem_wb.valid`.
- New adapters: `rtl/memory/{icache,dcache}_adapter.sv`, `memory_subsystem.sv`.
- Sim: `dram_model.sv`, SRAM stubs, `tb_pipeline` / `tb_icache_adapter` / `tb_dcache_adapter` / `tb_cache_integration`.
- Tools: `rv32i_iss.py`, `asm2hex.py`, `elf2hex.py`; asm fixtures under `tests/asm/`.
- Makefile `test-pipeline`, `test-icache`, `test-dcache`, `test-integration`.
- OoO cache RTL consumed from `archive/OOO_core/mp_ooo` (moved in `3085fda`); cache RTL itself unchanged.
- Later tree rename: `spot/` → `nettsend/`.

### Interface or contract changes

| Item | Detail |
| ---- | ------ |
| `cpu` ports | `imem_*`/`dmem_*` removed from top; use `dram_*` + `pkt_*`. |
| imem | Hold addr+rmask until resp; drop rmask in resp cycle; on redirect keep outstanding, drop that resp, then fetch target. |
| dmem | MEM-owned; hold until resp (≥1 cycle); at most one outstanding. |
| pkt | Combinational window; `pkt_pop` on EX fire of valid `PKT.POP` only. |
| Reset PC | `0xaaaaa000`. |

### How to verify

```bash
cd nettsend
make sim
make test-pipeline
make test-icache
make test-dcache
make test-integration
```

### Known limits

- No `ufp_interrupt`, no multiple outstanding dmem ops, no traps/CSR file (CSR subset added in the entry above).
- Packet window bypasses caches by design.

### Who is affected

- **Daniel**: pipeline and `cpu.sv` boundary changed under you — rebase before further pipeline edits.
- **Ethan**: feeder still sits outside the caches; contract unchanged at that time (`DEPTH` came later).
- **Constantine**: fixture format was still single-frame add-order then.
- **Sreeram**: docs and later scoreboard sit on top of this hierarchy.
