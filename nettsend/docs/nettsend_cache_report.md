# NettSend cache integration report

## Summary

The five-stage in-order `cpu_pipeline` now runs on the OoO I-cache / D-cache / arbiter / burst-adapter stack via thin protocol adapters. Packet window ports bypass the caches. Commit traces match the Python RV32I+PKT ISS across directed asm programs and random DRAM seeds.

## Hierarchy

```
cpu
├── cpu_pipeline          (imem/dmem/pkt contracts)
└── memory_subsystem
    ├── icache_adapter
    ├── dcache_adapter
    ├── cache_ro_dm_prf_nb   (UFP_LINE_SIZE=32)
    ├── cache_nb_npp_4a
    ├── cache_arbiter
    └── cache_adapter_nb → dram_*
```

## Contracts

| Port | Rule |
|------|------|
| imem | Hold `addr`+`rmask=0xF` until `resp`. Drop rmask in the resp cycle so the same address is not re-latched. On redirect, keep the outstanding request, drop that resp, then fetch the target. |
| dmem | MEM owns the request; hold until `resp` (≥1 cycle later). Adapter re-arms only after the bus goes idle (`armed`). At most one outstanding op. |
| pkt  | Combinational window read; `pkt_pop` only on `ex_fire`. |

## Files changed / added

**RTL:** `rtl/cpu.sv`, `rtl/cpu_pipeline.sv`, `rtl/pkg/types.sv`, `rtl/memory/{icache_adapter,dcache_adapter,memory_subsystem}.sv`

**Sim:** `sim/{tb_top,tb_pipeline,tb_icache_adapter,tb_dcache_adapter,tb_cache_integration,mem_delay,dram_model}.sv`, `sim/sram/*_array.sv`

**Tools/tests:** `tools/{rv32i_iss,asm2hex,elf2hex}.py`, `tests/asm/*`, `Makefile`

Cache RTL under `OOO_core/` is unchanged.

## Commands

```bash
cd spot
make sim                 # smoke (pipeline + pkt feeder)
make test-pipeline       # 6 asm × 20 seeds vs ISS
make test-icache
make test-dcache
make test-integration    # full cpu + caches × 10 seeds
make test                # all of the above
```

## Results

| Target | Status |
|--------|--------|
| `sim` | PASS |
| `test-pipeline` | PASS (6 programs × 20 seeds) |
| `test-icache` | PASS |
| `test-dcache` | PASS |
| `test-integration` | PASS (6 programs × 10 seeds) |

## Remaining limits

- No `ufp_interrupt` (tied 0)
- One outstanding data memory operation
- No misaligned access or trap support
- SRAM and DRAM are behavioral sim models only
- No Versal / AXI path yet

## Verilator notes

Suppressed noisy lint (`UNOPTFLAT`, width, unused) per-file via Makefile flags. No intentional latches in new RTL. Coordinate with anyone editing `cpu.sv` before pushing.
