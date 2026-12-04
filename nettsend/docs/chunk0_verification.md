# Chunk 0 verification record

Verified: November 8, 2026 (America/Chicago client date).

Result: **PASS for chunk 0: a reproducible legacy RTL baseline and checked version 1 interface declarations.** This is not a claim that the entire project is bug-free or that version 1 hardware is implemented.

Baseline repository revision: `8b27385170e28e8f42410995313e5753626513bb` (`8b27385`, Merge pull request #1 from IE421-497/sreeram). Results were obtained with the uncommitted chunk 0 changes in this working tree. No commit, push, board deployment, or clock/timing claim was made.

## Environment

| Tool/platform | Observed value |
| --- | --- |
| Machine | Darwin, arm64 |
| Verilator | 5.054, 2026-11-01, installed through Homebrew for this verification |
| RISC-V compiler | Homebrew LLVM clang 23.1.2, `/opt/homebrew/opt/llvm/bin/clang` |
| RISC-V linker | Homebrew LLD 23.1.2, `/opt/homebrew/opt/lld/bin/ld.lld` |
| Binary conversion | `/opt/homebrew/opt/llvm/bin/llvm-objcopy` |
| Host/C++ compiler | Apple clang 17.0.0, `/usr/bin/clang` and default `c++` |
| Python | 3.13.15 |
| Make | GNU Make 3.81 |
| Cache RTL | `../archive/OOO_core/mp_ooo`; cache implementation unchanged |

## Reproduction

Run from `nettsend/`:

```sh
make tools
make contract-check
make test
make check riscv
git diff --check
```

`make test` now includes build-runner tests, generated-contract tests, strict C header compilation, a SystemVerilog contract test, memory-model reset/seed tests, the legacy smoke test, pipeline/ISS comparisons, I-cache/D-cache tests, and CPU/cache/ISS comparisons. Assertions are enabled for the RTL simulations. Missing Verilator is an error. To intentionally regenerate declarations after an approved contract change, run `make contract` and review both outputs.

Override the cache checkout with `make OOO=/absolute/path/to/mp_ooo test` if necessary. `PIPELINE_SEEDS`, `INTEGRATION_SEEDS`, and the two timeout variables support focused debugging; the results below use the full default seed sets.

## Results

| Check | Result | Evidence |
| --- | --- | --- |
| Build-runner negative/positive tests | PASS | Five unittest methods, including both simulator paths rejecting failures despite a stale trace, comparator failure, missing simulator/cache, override, and success path |
| Contract generator/schema tests | PASS | Six unittest methods; includes sixteen malformed-schema subcases, stale/missing-file detection without writes, all generated constants, field widths, and ticket bytes |
| C header | PASS | C11 compile with `-Wall -Wextra -Werror`; independent assertions for ISA, register map, wire layout, and full-width fields |
| SV contract | PASS | Compiled and executed with `--assert`; packed widths, enums, full 64-bit context/sequence/timestamp values |
| Memory models | PASS | Twelve word reads and twelve four-beat bursts across repeated/different seeds; data integrity, latency replay after reset, and seed-dependent latency |
| Packet smoke | PASS | `PASS price 10000` |
| Pipeline | PASS | Six programs x twenty seeds = 120 DUT runs and 120 matching ISS traces |
| I-cache adapter | PASS | Eight instruction fetches; each word compared with expected backing memory |
| D-cache adapter | PASS | Shadow-memory checks for word/byte writes, read-after-write, and line changes |
| CPU + caches | PASS | Six programs x ten seeds = 60 DUT runs and 60 matching ISS traces |
| Shared fixture + host check | PASS within its scope | 52-byte fixture; side 0, price 10000, quantity 100, best bid 10000 |
| RISC-V builds | PASS | `tick.elf`, `tick.bin`, and `tick_pkt.elf` built successfully |
| Patch whitespace | PASS | `git diff --check` |

The combined RTL/test command exited zero and ended with `PASS all NettSend tests`. An independent log check verified every expected program/seed pair appears exactly once in each suite and that each case contains both a DUT completion and an ISS success with the same instruction count. No Verilator `%Error` or `%Warning` appears in that final log under the existing per-warning lint policy.

| Program | Retired instructions per trace | Pipeline passes | Cache-integration passes |
| --- | --- | --- | --- |
| `alu_fwd` | 8 | 20 | 10 |
| `branch_stall` | 8 | 20 | 10 |
| `load_use` | 9 | 20 | 10 |
| `pkt_basic` | 7 | 20 | 10 |
| `pkt_multi` | 10 | 20 | 10 |
| `store_load` | 16 | 20 | 10 |

Pipeline seeds: `1 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67`.

Cache-integration seeds: `1 2 3 5 7 11 13 17 19 23`.

## Problems found and corrected

1. The Makefile referenced a cache directory absent from this checkout. The default now uses the archived source tree, accepts an override, and checks for missing sources explicitly.
2. Simulator commands inside shell loops did not fail fast. A failing run could fall through into comparison with an old trace. Both loops now stop immediately; isolated tests verify that the comparator is not invoked after a simulated tool failure.
3. The smoke recipe attempted to skip missing Verilator in one recipe shell, but subsequent recipe lines would still execute. A required preflight now fails explicitly rather than treating missing verification as success.
4. Simulation PRNG state was assigned in both `initial` and `always_ff` processes. Verilator 5.054 rejected this ownership violation; time-zero seeding also depended on initialization order. Both models now seed in their clocked reset branch, with no new lint suppression. The dedicated behavioral test verifies repeatability and actual latency variation.
5. The I-cache test printed returned words without comparing their contents. It now fails on a word mismatch.

The synthesized CPU/cache datapath was not changed in chunk 0. New version 1 types are elaborated independently; the legacy pipeline, ISA wrappers, and ISS remain on their existing semantics.

## Interface decisions completed

See [rtl_interface_v1.md](rtl_interface_v1.md) for request/response backpressure, reset cancellation, serialized release/send, invalid reads/encodings, context/slot generations, byte order, register snapshot semantics, defaults, and board discovery.

The canonical [JSON schema](../contracts/nettsend_v1.json) generates both the [RTL package](../rtl/pkg/nettsend_v1_pkg.sv) and [software header](../sw/nettsend_v1.h). The four-byte wire magic is now `NTSD`, hexadecimal `4e 54 53 44`, while the version 1 ticket remains 56 bytes.

| File | SHA-256 of verified bytes |
| --- | --- |
| `contracts/nettsend_v1.json` | `6d90a6342e9f4eefeff646421e9f2cc73136723bfacf0b4385ce56f84c9d0935` |
| `rtl/pkg/nettsend_v1_pkg.sv` | `de26ba9eaf8d46a0b4f209b88c0c64fdf7186cc930cf5fb83eb389620a9bc845` |
| `sw/nettsend_v1.h` | `4c1dc07bdc19706e93974d8d3d631094f841eefdfd7edfce5601628411c852b5` |

## Local logs and limits

Full local logs are preserved in ignored build-output storage:

- `sim/obj_chunk0/test.log` - final combined regression; SHA-256 `1477601c98f080ee8b1e1f379574d57afa0d0a342868e52161a144118d150101`.
- `sim/obj_chunk0/build.log` - fixture/host check and RISC-V builds; SHA-256 `89c8768633d79c70508a388406ff51aaa05e9ec8f6b745f8545ae577d2518777`.
- `sim/obj_chunk0/initial-baseline.log` - initial run showing the PRNG ownership compile failure before correction.

These logs are local evidence, not tracked source; a fresh clone reproduces results with the commands above. `make clean` removes compiled simulation directories but preserves this evidence directory.

Known boundaries:

- This directed/random-delay baseline is not an exhaustive proof of all RV32I inputs or stall combinations. No FPGA synthesis, CDC proof, board test, or physical latency measurement was performed.
- The new contract tests verify declarations and agreement between languages. The future handshake/ownership/receive/transmit state machines still require the behavioral tests in their implementation chunks.
- The existing C workload still has the documented empty-ask signed-overflow problem and compile-time packet constants. Its passing host check verifies fixture outputs only; its timing is not accepted as a performance result. Correct the workload and use runtime data in chunk 2.
- Complete C executables were built, not run to completion on RTL. Cycle CSRs remain unimplemented until chunk 1; the host's printed `rdcycle 0` is expected host fallback behavior, not a CPU measurement.
- Verilator's generated C++ build emits an Apple-clang warning for its unsupported `-Wno-unnecessary-virtual-specifier` option. Builds and runs succeed; this is a host-tool warning, not an RTL warning. The pre-existing cache lint suppressions remain in place, so passing these simulations is not a claim of clean unrestricted lint.
- Board/device, MAC configuration, physical stream width/backpressure, clocks/FEC/transceivers, and NoC endpoints were unavailable and are explicitly recorded as unknown. They do not block chunk 0.
