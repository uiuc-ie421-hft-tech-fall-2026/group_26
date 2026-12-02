# Chunk 1 verification record

Verified: November 8, 2026 (America/Chicago client date).

Result: **PASS for pipeline completion, the four counter CSRs, precise fault/halt behavior, and actual-effect observability.** This is directed/random-delay simulation evidence, not an exhaustive proof of all possible programs or an FPGA timing result.

Baseline revision: `8f0cb51d28ea1fa2ea8d1de76445dffd945f84a8` (`Finished Chunk 0`). Results use the uncommitted chunk 1 source changes. No commit, push, or hardware deployment was performed.

## What changed

- Added 64-bit cycle and retired-instruction counters, serialized read-only low/high CSR access, and counter/fault/trace outputs on the pipeline and CPU wrapper.
- Added complete encoding validation and visible faults for unsupported instructions/CSR operations, misaligned data accesses/taken targets, and instruction/data response errors. Faulting/younger instructions have no architectural completion; older successful work drains before sticky halt.
- Qualified retirement, requests, and packet pulses during reset. Preserved instruction identity through holds and redirects, and narrowed load-use hazard checks to real source operands.
- Dropped instruction read masks in all response cycles, including discarded wrong-path responses, so a drained response cannot relatch the old fetch as a new request.
- Carried actual packet read/pop events through MEM/WB into typed retirement records. Added completion-time events and independent event-to-retirement scoreboards. Ticket enqueue stays zero until implemented.
- Updated the ISS, assembler, and tests together. The cache implementation and frame-relative packet semantics remain unchanged.

The full implemented behavior, interface ports, CSR subset, fault values, and limitations are specified in [core_contract.md](core_contract.md).

## Reproduction

Run from `nettsend/`:

```sh
make lint-core
make test-core-contract
make test
make check
make -B riscv
git diff --check
```

`make test-core-contract` builds a normal reset configuration and a near-rollover configuration and runs the independent reference/toolchain unit tests plus 232 RTL/reference comparisons. `make test` also runs all preserved baseline checks. A final focused core-contract run repeated the stricter checks after adding explicit fetch-error injection coverage and removing an obsolete EBREAK shortcut from the ISS.

The normal RISC-V build remains `rv32i_zicsr`, without an M/C/privileged or full Zicntr claim. Forced rebuilds of `tick.elf`, `tick.bin`, and `tick_pkt.elf` succeeded. Full C execution on TCM belongs to chunk 2.

## Verification results

| Check | Result | Detail |
| --- | --- | --- |
| Core lint | PASS | `-Wall`, assertions, warnings fatal; only unused declarations/parameters, legacy filename, and legacy EOF-newline warnings excluded |
| Core-contract runtime comparisons | PASS | 58 scenarios x seeds 1, 2, 7, 23 = 232 cases |
| Independent counter checks | PASS | Clock-edge and retirement models checked every cycle, including stall/reset/halt and rollover |
| CSR sampling/reference | PASS | 176 CSR samples in core-contract cases; cycle values from independent edge counts, INSTRET from independent executed-instruction counts |
| Complete state comparison | PASS | 1,928 reference retirements across core-contract cases; traces, all 32 registers, checked memory, fault metadata, and actual POP count compared |
| Pipeline/ISS | PASS | Eight programs x twenty delay seeds = 160 cases |
| CPU + caches/ISS | PASS | Eight programs x ten DRAM seeds = 80 cases |
| Python unit tests | PASS | Five build tests, six schema tests, eight reference tests; includes an independent LLVM encoding cross-check |
| Contract C/SV, memory models, smoke, cache adapters | PASS | All chunk 0 checks still pass |
| Host fixture check / forced RISC-V build | PASS within scope | Fixture output check and current-platform builds; host timing is not a benchmark result |
| Whitespace | PASS | `git diff --check` |

Combined total: **472 runtime RTL/reference cases**, plus the independent unit, structural, smoke, and adapter checks. The full command ended with `PASS all NettSend tests`; the final focused command ended with `PASS core contract: 232 runtime program/seed comparisons with independent counters and actual-effect checks`.

An independent scan of the full test log verified every expected program/seed pair appears exactly once and contains both DUT completion and a matching ISS instruction count. The core-case JSON similarly has all 232 unique scenario/seed pairs marked PASS.

| Valid assembly program | Instructions per trace | Pipeline passes | Cache-integration passes |
| --- | --- | --- | --- |
| `alu_fwd` | 8 | 20 | 10 |
| `branch_stall` | 8 | 20 | 10 |
| `counters` | 11 | 20 | 10 |
| `flush_effects` | 9 | 20 | 10 |
| `load_use` | 9 | 20 | 10 |
| `pkt_basic` | 7 | 20 | 10 |
| `pkt_multi` | 10 | 20 | 10 |
| `store_load` | 16 | 20 | 10 |

Pipeline seeds: `1 2 3 5 7 11 13 17 19 23 29 31 37 41 43 47 53 59 61 67`.

Cache-integration seeds: `1 2 3 5 7 11 13 17 19 23`.

## Potential bugs explicitly exercised

1. **Counting a held WB instruction repeatedly.** An independent retirement model checks every cycle; contiguous identities and effect queues catch duplicate/omitted retirement. MEM stalls and CSR serialization are included.
2. **Reading INSTRET before older work completes, or including the CSR itself.** CSR reads wait for older MEM/WB work. The ISS derives the answer from its own prior instruction count, independently of DUT counter values.
3. **Losing a CSR result through forwarding or a later stall.** Directed CSR dependencies and three generated 100-operation programs exercise arithmetic, signed/unsigned operations, loads/stores, dependencies, branches, and delayed responses.
4. **Dropping high counter bits or mishandling low-half carry.** A separately elaborated configuration resets cycle near `0xFFFFFFF0` and INSTRET near `0xFFFFFFFC`; both cross into nonzero upper halves under the independent checker.
5. **Treating a zero-valued nonzero CSR source register as a read-only access.** All legal zero-source forms pass; read-only writes reject by register index/immediate, including a nonzero register whose contents are zero.
6. **Faulting on an unused misaligned branch target, or writing JAL's link register before a target fault.** Taken and not-taken cases compare fault metadata and complete register state.
7. **Aliasing unsupported funct7/funct3 encodings to valid ALU or memory operations.** Directed reserved opcodes, M multiply, illegal shifts/branches/load/store widths, malformed packet controls, unimplemented SEND, ECALL/EBREAK/FENCE.I, and unsupported CSR accesses fault before effects.
8. **A younger fault or POP escaping an older bus error.** Older data-response errors take priority; suffix writes/register changes/POPs are checked against the reference prefix. Faulting stores use a responder that returns an error without writing.
9. **A wrong-path fetch error becoming a visible CPU fault.** The injection coverage counter confirms the wrong-path error actually reached the interface in all four delay seeds; all four continue without a fault. This test cannot pass merely because the bad address was never fetched.
10. **Sampling an error input without a valid response.** A valid CSR/memory workload runs with error flags deliberately asserted in non-response cycles and remains correct.
11. **Reset leaking a request, POP, retirement, or stale fault.** Tests interrupt outstanding fetch, blocked data memory, a CSR sample, a POP, and an existing halt. Reset gating and checker state restart are verified.
12. **Inferring a packet release instead of observing it.** Actual completion pulses are queued by instruction identity, carried to the trace, and compared with reference POP counts. Flushed/faulted work produces no fabricated retirement events.

Final core-case outcomes: 56 successful program runs, 76 illegal-instruction halts, 24 unsupported-CSR halts, 60 misalignment halts, and 16 bus-error halts. All are expected outcomes, not test failures.

## Reference and structural issues found during implementation

- The assembler's first pass counted unsigned `li 0xFFFFFFFF` as two instructions while the second pass emitted one signed-immediate instruction. This corrupted later labels. Both passes now size the signed 32-bit value consistently; LLVM output independently matches a program containing this boundary and CSR/fence encodings.
- Signed byte/halfword loads produced correct register values in the ISS but formatted negative Python integers in traces instead of 32-bit unsigned bit patterns. Trace values are now normalized; generated programs exposed the issue and dedicated unit cases preserve the fix.
- The old reference considered EBREAK a harness halt. It now follows the implemented visible-fault policy; only the observed `jal x0,0` is a successful test terminator.
- A separate strict lint pass exposed combinational feedback between new event/result wiring and operand/fault calculation. Splitting those combinational stages removed the feedback. `lint-core` does not suppress UNOPTFLAT, LATCH, width, or multiple-driver warnings.

## Evidence and environment

Environment remains Darwin arm64, Verilator 5.054, LLVM/LLD 23.1.2, Apple host clang 17.0.0, Python 3.13.15, and GNU Make 3.81, as recorded in [chunk0_verification.md](chunk0_verification.md). The known generated-C++ warning about Apple's unsupported `-Wno-unnecessary-virtual-specifier` remains a host-tool warning; builds succeed.

Local ignored evidence is preserved in `sim/obj_chunk1/`: `test.log`, `lint.log`, `core-contract-final.log`, `reference-unit.log`, `core-cases.log`, `results.json`, `build.log`, and `riscv-build.log`. Per-case program/trace/state/timing files are in `sim/obj_core_contract/cases/`; these regenerate when the target runs.

| Evidence/source | SHA-256 |
| --- | --- |
| Full combined `sim/obj_chunk1/test.log` | `93ea7ea1173e093289c74da73881bad4678976c8785b37e4fcffd7c1d4e95aed` |
| Strict `sim/obj_chunk1/lint.log` | `c4356b5f54bd95af3b7078f33e38bd26abf70fe6f353a503604e3c9ef3888f0f` |
| Core-case `sim/obj_chunk1/results.json` | `32466a06261f889027a9c8e2d2f84fb76c69845e2e9f4b0a81717f4ff1b0bce5` |
| `rtl/cpu_pipeline.sv` | `00c979588429f25488a0730ef56149b49b2e9b7effdaba9b00924356d7a7710f` |
| `rtl/pkg/types.sv` | `0dcbd1d7f1ff0ce6156d7a72cd296847424600b362e39b53ceb39b47b1109069` |
| `sim/core_checker.sv` | `959684da7df14cec3e7bfb49962aeb9cde1ad5a9fe8c9cb694cf2de4fdf1d9f3` |

## Remaining limits

The current cache wrapper cannot report bus errors and ties the new core error inputs low. The direct pipeline harness verifies that protocol with injected errors; future local/bus memories must supply real error responses and enforce no write on error. No privileged trap handler, address protection, timeout watchdog, board run, synthesis/timing closure, or exhaustive formal proof is claimed.

Packet accesses are still the legacy combinational frame window, and POP is still its execute-time legacy effect; the tests establish no duplicate/flushed effects in this blocking core, not completion of the synchronous version 1 ownership protocol. SEND remains unsupported. Full ELF execution on TCM, runtime packet loading, and correction of the C workload's known overflow remain chunk 2 and later work.
