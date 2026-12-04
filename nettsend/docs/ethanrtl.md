# Ethan's RTL implementation plan
## Goal and scope

Build the hardware that receives validated Ethernet / IPv4 / UDP / MoldUDP64 market data, exposes selected ITCH messages to the existing five-stage RISC-V CPU, and transmits laboratory UDP test tickets produced by a small software strategy. Keep an ordinary-load implementation available so the benefit of custom packet reads can be measured fairly.

Use [Architecture_Master.pdf](Architecture_Master.pdf), especially sections 4-10, as the target contract. Use [architecture.md](architecture.md) to understand the starter and [nettsend_cache_report.md](nettsend_cache_report.md) to understand the cache milestone. Record and resolve contract ambiguities before implementing the affected interface. Do not silently combine the starter and version 1 ISA semantics.

The first milestone is the correct simulated receive-to-ticket path. Physical MAC, Versal deployment, and NoC experiments follow. Complete order-book reconstruction, exchange order entry, TCP offload, and Linux on this RV32 core are outside that milestone.

## Starting point

- `rtl/cpu_pipeline.sv` contains the five-stage pipeline, explicit stage valid bits, forwarding, memory handshakes, and commit monitoring. Audit and extend these mechanisms rather than rebuilding the core.
- `rtl/cpu.sv` wraps the pipeline and `rtl/memory/memory_subsystem.sv`. The cache report records passing directed and randomized simulations; rerun them before relying on this checkout.
- Packet reads currently use a combinational, frame-relative window. `PKT.POP` is gated in execute. There is no `NET.SEND` implementation.
- `sim/pkt_axis_feeder.sv` is an 8-bit, single-frame simulation feeder. The pipeline/cache testbenches also have synthetic multi-frame contexts; these are not a validated multi-message receive subsystem.
- Chunk 2 integrates the complete ordinary-load workload, split TCM loading, and a measurement harness. See [chunk2_verification.md](chunk2_verification.md).
- At the chunk 0 baseline, the C workload emitted `rdcycle` without CSR support. Chunk 1 now implements cycle/retirement counter reads and independently checked instrumentation; see [core_contract.md](core_contract.md).
- The linker now maps code into 16 KiB ITCM and program data, runtime packet bytes, and stack into 32 KiB DTCM.

## Working rules

1. Work through the chunks in order. Each chunk should end in a reviewable change with its exit checks passing. Split a chunk into several commits when useful.
2. Keep the existing pipeline and cache regression paths available. Introduce a selectable TCM system wrapper rather than deleting the cache implementation.
3. Begin with one clock and vendor-independent interfaces. Add clock crossings in wrappers after the single-clock system works.
4. Include assertions and a self-checking test with each functional RTL chunk. Add the complete executable regression as soon as the loader works.
5. Treat proposed filenames and Makefile targets below as names to introduce, not existing commands.
6. Mark a chunk complete only when its exit evidence is saved. A waveform or a smoke-test print alone does not close a full-system gate.

## Chunk 0 - Reproduce the baseline and freeze the interfaces

**Why first:** establish a reliable starting point and avoid implementing incompatible versions of the packet and ticket contracts.

Steps:

1. Work from `nettsend/`, not the older `spot/` path used in the documents.
2. Repair or parameterize the Makefile's cache-source location. It currently points at `../OOO_core/mp_ooo`; this checkout has `../archive/OOO_core/mp_ooo`.
3. Run the existing smoke, pipeline, cache-adapter, and cache-integration suites. Save tool versions, revision, commands, and results. Record missing tools separately from test failures.
4. Define shared SystemVerilog types for packet requests/responses, message descriptors, release/send handshakes, ticket commands, and fault reasons. Keep full-width sequence numbers and timestamps.
5. Specify reset cancellation, request acceptance, response lifetime, side-effect completion, and invalid-encoding behavior. Define a generation identifier that prevents responses from a released/reset context being reused.
6. Freeze version 1: message-relative offsets, unsigned byte/halfword reads, opcode `0x0B`, `NET.SEND` funct3 `110`, and the software-visible ISA version.
7. Establish one register/constant definition that generates the RTL package and C header. Record provisional capacities and the local MMIO map.
8. Resolve the PDF's ticket-magic ambiguity: a four-byte field cannot contain the eight ASCII characters `NettSend`. Choose the exact four bytes with the software/receiver interface before implementing the serializer.
9. Record board/MAC details if available. Leave physical stream adaptation parameterized until the device, port mode, width, metadata, and clocks are known.

Touch/add: `Makefile`, `rtl/pkg/`, a shared interface/register definition, and a short interface decision record.

**Done when:** baseline results are recorded and both RTL and software can use one unambiguous interface definition. No board is required.

### Chunk 0 completion checklist - verified November 8, 2026

Status: **complete for the generic RTL baseline and version 1 interface contract**. The version 1 execution/receive/transmit hardware is still future work. Ethan owns all RTL implementation; the older role split in `roadmap.md` does not allocate RTL work for this plan.

- [x] Run builds from `nettsend/`; fix the default cache-source path to `../archive/OOO_core/mp_ooo` and allow an `OOO` override with a useful missing-source error.
- [x] Install the missing Verilator tool and record compiler, simulator, Python, make, platform, and repository revision in [chunk0_verification.md](chunk0_verification.md).
- [x] Reproduce the smoke test, all 120 pipeline/ISS runs, both cache-adapter tests, and all 60 cache-integration/ISS runs. The final combined `make test` passes with assertions enabled.
- [x] Fix test failure propagation so a failed simulator cannot be hidden by an old trace; missing Verilator now fails rather than reporting a skipped simulation as success. Add isolated negative tests for simulator/comparator failures and missing tools/cache paths.
- [x] Fix random-seed initialization in the memory simulation models to have one clocked owner. Verify data correctness, different observed latency for different seeds, and replay of latency after reset with the same seed.
- [x] Strengthen the I-cache adapter test to compare every returned instruction against expected data rather than only printing it.
- [x] Define version 1 packet request/response, descriptor/context, release, SEND request/response, ticket staging/command, and fault types in the generated [RTL package](../rtl/pkg/nettsend_v1_pkg.sv), preserving 64-bit identities and timestamps.
- [x] Freeze handshake, cancellation/reset, completion, invalid-encoding, stale-generation, ownership, and byte-order rules in [rtl_interface_v1.md](rtl_interface_v1.md). Keep the legacy frame-relative ISA separate.
- [x] Freeze the version 1 opcode/funct3 assignments, message-relative reads, unsigned field extraction, and ISA version. These are declarations/contracts, not newly implemented CPU instructions.
- [x] Add [one JSON definition](../contracts/nettsend_v1.json) and [generator](../tools/gen_contract.py) for the RTL package and [C header](../sw/nettsend_v1.h), including register offsets, capacities, reason codes, telemetry, and ticket layout. Freshness and malformed-schema tests pass; C and SystemVerilog checks pass.
- [x] Resolve the four-byte ticket magic as ASCII `NTSD` (`4e 54 53 44`); preserve the 56-byte version 1 payload.
- [x] Search for board/MAC information and record unavailable deployment inputs explicitly. Leave vendor stream/clock/NoC adaptation parameterized for chunk 12.
- [x] Confirm fixture/host checks and both RISC-V executable builds pass. This checks buildability and fixture outputs, not complete C execution in RTL or a valid latency benchmark.

Evidence and reproduction commands: [chunk0_verification.md](chunk0_verification.md). That report preserves the limits at the chunk 0 baseline. Counter support is now covered by chunk 1 below; the workload and board work remain later chunks.

## Chunk 1 - Make core completion and counters trustworthy

Depends on: chunk 0.

Steps:

1. Audit stage validity and advancement under instruction-fetch stalls, data stalls, load-use hazards, and redirects. Hold instruction identity and operands stable while stalled.
2. Define one architectural retirement event. Assert that an instruction retires at most once and that flushed instructions cannot create an external side effect.
3. Add 64-bit cycle and retired-instruction counters. Support the read-only CSR accesses needed for `rdcycle`, `rdcycleh`, `rdinstret`, and `rdinstreth`; document the implemented CSR subset and match compiler flags to it.
4. Make unsupported instructions, unsupported CSR accesses, and unsupported/misaligned ordinary memory operations fail visibly. A documented halt/fault interface is sufficient for this milestone; a full privileged trap system is a separate scope choice.
5. Expose stable trace fields for instruction identity, retirement, memory effects, packet transactions, releases, and ticket enqueues. Check actual side-effect handshakes instead of inferring them from decoded opcodes.

Touch/add: `rtl/cpu_pipeline.sv`, `rtl/pkg/types.sv`, counter/fault logic, `sim/tb_pipeline.sv`, directed assembly tests, and matching ISS behavior.

**Done when:** reference comparisons pass under randomized fetch/data delays; counter values match independently counted cycles/retirements; stalls do not duplicate retirement.

### Chunk 1 completion checklist - verified November 8, 2026

Status: **complete for the current blocking pipeline, counter subset, precise fault/halt behavior, and trace/checker integration**. The implemented contract is in [core_contract.md](core_contract.md); results and limits are in [chunk1_verification.md](chunk1_verification.md).

- [x] Audit stage advancement, fetch/skid redirect handling, forwarding, and held operand refresh. Assert stable held identity, unique contiguous retirement, redirect squash, and suppression of reset/fault side effects.
- [x] Gate retirement and register/memory/packet effects during reset, drain older work on faults, and suppress younger execution.
- [x] Add 64-bit cycle and retirement counters with the four read-only low/high CSR addresses. Serialize reads behind older work; test all zero-source CSRRS/CSRRC/CSRRSI/CSRRCI forms and reject writes, including nonzero register indices containing zero.
- [x] Check counter values against independent edge/retirement counts on every cycle. Verify read timing, dependencies, halted behavior, reset interruption, and low-half rollover with nonzero high halves.
- [x] Add visible sticky fault/halt outputs and metadata for invalid instructions/CSR accesses, misaligned memory/taken targets, and injected instruction/data bus errors. Verify precise state and older bus-error priority.
- [x] Export typed retirement and completion-time events through pipeline/CPU outputs. Save actual packet read/pop events through MEM/WB; correlate real event identities with retirement. Keep unimplemented ticket enqueue explicitly zero.
- [x] Update the ISS, small assembler, testbenches, and build sources together. Fix unsigned signed-load trace formatting and unsigned `li` label sizing; independently cross-check selected instruction encodings against LLVM.
- [x] Pass 232 core-contract cases (58 scenarios x four delay seeds), comparing complete traces, all registers, checked memory, faults, and actual release counts. This includes five reset interruption scenarios and generated dependency programs.
- [x] Pass all eight valid assembly programs across twenty pipeline seeds (160 comparisons) and ten cache-integration seeds (80 comparisons), with independent counter/effect scoreboards active.
- [x] Pass `make lint-core` without suppressing loop, latch, width, or multi-driver warnings; split event/result construction from operand/fault calculation to eliminate combinational feedback warnings.
- [x] Pass the complete `make test`, LLVM/reference unit checks, fixture/host checks, forced RISC-V rebuilds, and patch whitespace checks. Preserve evidence in the verification report and local logs.

Chunk 1 verifies core-side bus errors through the pipeline harness. Chunk 2 connects the local-memory error responses and the cached wrapper's MMIO guard. Full privileged traps and synchronous version 1 packet reads and release remain later work.

## Chunk 2 - Add synchronous local memory and run a complete ELF

Depends on: chunk 1. Closes G0 when the corrected workload also passes.

Steps:

1. Add synthesizable synchronous instruction/data RAM wrappers. Start with the PDF's provisional 16 KiB instruction and 32 KiB data budgets, byte write enables, and explicit access latency.
2. Define the memory map with the linker/loader interface. Preserve reset PC `0xAAAAA000` if practical; make instruction, read-only data, globals, BSS, and stack placement explicit.
3. Add a selectable system wrapper for TCM versus the existing cache hierarchy. Keep their response contracts consistent and prevent MMIO from being cached.
4. Extend ELF loading to initialize all loadable segments in the correct memories, honor BSS initialization, and reject out-of-range images. Check byte-address versus word-index conversion in hex loading.
5. Add runtime loading of packet bytes into the ordinary-load baseline memory. Avoid compiling the fixture bytes into constants that substitute for parsing.
6. Run the complete ordinary-load executable to an explicit completion marker with a timeout. Check results against the reference and measure a named workload region.
7. Require the software integration input to fix the empty-ask overflow, define empty-side behavior, and pass host arithmetic checks. Inspect disassembly for unsupported instructions and constant-folded parsing.

Touch/add: `rtl/memory/` TCM modules, system wrapper, `tools/elf2hex.py`, executable testbench, `Makefile`, and coordinated `sw/link.ld`/startup changes.

**Done when:** the full ordinary-load ELF runs correctly on synchronous memory with runtime data, and cycle/instruction counts identify their measurement boundaries.

### Chunk 2 completion checklist · December 2, 2026

- [x] Add synchronous 16 KiB ITCM and 32 KiB DTCM with byte write enables and reset cancellation. Select the local or cached RTL top at build time.
- [x] Preserve reset PC `0xAAAAA000` and define the linker layout, initial stack, BSS, and runtime packet reservation.
- [x] Reserve MMIO on both paths and verify that cached core reads, writes, and fetches to the aperture fault before reaching a cache or DRAM.
- [x] Load all ELF program segments into validated bank images, zero-fill BSS, and verify malformed and out-of-range ELF handling.
- [x] Boot the same ordinary-load ELF with eight runtime frames. Verify the explicit exit marker, timeout, retirement traces, final DTCM, and packet results against independent checks.
- [x] Remove the empty-ask signed overflow, define zero as the empty-side price, and pass sanitizer checks and the executable encoding audit.
- [x] Cross-check the software cycle delta against testbench clock edges and record retirements for the interval between the two `rdcycle` samples.
- [x] Pass `make test-elf` and `make test check riscv`. Record measurements, evidence, and FPGA verification scope in [chunk2_verification.md](chunk2_verification.md).

## Chunk 3 - Implement synchronous bounded packet reads

Depends on: chunk 2. Use a synthetic message responder before the real receive path exists.

Steps:

1. Add a packet execution unit with `req_valid`, `req_ready`, offset/width, and response-valid/data/error signals. Freeze whether responses are pulses or held until capture.
2. Allow one outstanding packet read. Send each request once, stall the owning instruction until its response is captured, and route results through normal forwarding/writeback.
3. Compute `rs1 + sign_extended_imm12` with enough width to detect negative offsets and arithmetic overflow before narrowing an address.
4. Check current context, field width, and message bounds before touching storage. Support unaligned packet fields and big-endian unsigned extraction.
5. Invalid reads return zero and set a per-message sticky read fault. Keep that fault until release/reset and expose it through status.
6. Validate operand restrictions for VALID/LEN/POP/SEND and reject reserved encodings. Cancel pending work consistently on reset and reject stale-generation responses.
7. Implement the ordinary-load view of the same runtime message bytes with the same synchronous local-memory latency. Both paths must share metadata, status, release, and eventual send behavior.

Touch/add: `rtl/network/pkt_exec.sv`, packet interface types, `rtl/cpu_pipeline.sv`, test responders, `sw/pkt.h`, and ISA/ISS tests.

**Done when:** every width/alignment and boundary case passes, including absent context, negative/overflow offsets, delayed responses, dependencies, and reset during a request. No read crosses into a neighboring message.

### Chunk 3 completion checklist · December 2, 2026

- [x] Add a synchronous version 1 packet controller with stable valid/ready requests and responses, one outstanding read, and normal forwarding and writeback.
- [x] Check widened offset arithmetic, context, and full field bounds before issuing a request. Verify big-endian results and zero extension at every byte alignment.
- [x] Latch sticky read faults, expose status and length, cancel on reset, and reject stale generations through result consumption.
- [x] Use the same controller and backend for ordinary loads and custom instructions. Reserve a full 2 KiB ordinary-load view before the stack.
- [x] Validate packet encodings and suppress wrong-path, reset, and faulting effects. Keep CPU-side POP release and SEND queued for their implementation chunks.
- [x] Verify 192 RTL/reference runs and 164 checked backend requests. Pass `make test-pkt-v1` and the full regression. See the [chunk 3 verification record](chunk3_verification.md).

## Chunk 4 - Serialize release and complete the two-path comparison

Depends on: chunk 3. Closes G1 using synthetic message contexts.

Steps:

1. Replace the execute-stage `pkt_pop` pulse with completion-qualified release-valid/release-ready behavior. Latch the operation so acceptance cannot be repeated during a stall.
2. Drain older work before release and prevent younger message reads or command stores from overtaking it. Define the same serializing mechanism for SEND, with its enqueue destination added in chunk 9.
3. Advance the current descriptor/generation only on an accepted release. An empty release has no storage effect; reset suppresses all release/send handshakes.
4. Update release/send software wrappers with compiler memory clobbers and update reference semantics together with RTL.
5. Run both complete executables against identical runtime synthetic messages. Their strategy results must agree; measure cycles and retired instructions for the same region.
6. Stress release with older stores, delayed fetches, taken branches, held responses, and reset. Check stable context across two 32-bit reads of a 64-bit field.

**Done when:** one completed POP produces one release, flushed work produces none, and both complete workloads agree under randomized stalls. Save the initial comparison; it is not yet a network receive benchmark.

### Chunk 4 completion checklist · December 2, 2026

- [x] Serialize POP behind older MEM and WB work. Hold the captured generation until one valid/ready completion and correlate that handshake with retirement.
- [x] Verify that only an occupied release advances the synthetic owner and clears its sticky fault. Check empty POP, stale generation, prior faults, and cancellation on reset.
- [x] Check stable sequence and ingress timestamp halves before release and correct metadata after descriptor advance, including zero metadata when the queue is empty.
- [x] Use the same memory-clobbered POP wrapper in both firmware builds. Provide the shared drain rule and an opt-in compiler wrapper for the later SEND integration.
- [x] Pass 224 directed RTL/reference cases and 40 complete ELF runs. Verify identical strategy results using the same runtime replay batches under fixed and seeded stalls.
- [x] Save cycle and retirement counts for the same replay region. See the [chunk 4 verification record](chunk4_verification.md).

## Chunk 5 - Build packet slots and descriptor ownership

Depends on: chunk 4. Inject descriptors directly before adding a parser.

Steps:

1. Add parameterized synchronous packet storage: provisionally four 2048-byte slots, with banked access for unaligned fields. Define arbitration between receive writes and CPU reads.
2. Add a free-slot allocator, slot generations, and reference counts. Keep allocated message contents immutable while CPU-visible.
3. Add a sixteen-entry descriptor queue and a stable current descriptor. Include message offset/length, slot/generation, sequence, epoch, type/stock locate, timestamps, and status.
4. Stage candidate descriptors privately. Reserve enough capacity for all admitted messages before publishing any from a frame; expose the committed group atomically.
5. Recycle a frame slot only after its final reference is released. Recycle frames with no admitted messages after sequence accounting.
6. Connect accepted POP operations to descriptor advancement and reference release. Assert against double free, reference underflow, stale generations, and access to unallocated slots.

Touch/add: `rtl/network/packet_store.sv`, `slot_allocator.sv`, `descriptor_queue.sv`, and ownership tests.

**Done when:** injected multi-message/multi-frame sequences survive wraparound, queue full, simultaneous events, delayed reads, release, and reset without byte corruption or early slot reuse.

- [x] Implement synchronous, banked storage with bounded unaligned CPU reads and concurrent receive writes to a different slot.
- [x] Allocate slots with generation tokens. Track initialized bytes and recycle each slot after the last reference, an explicit discard, or a zero-message commit.
- [x] Reserve, stage, and atomically publish complete descriptor groups. Verify capacity handling, abort, wraparound, and simultaneous release and commit.
- [x] Connect the version 1 CPU to the owner. Verify stable read responses, stale-token rejection, reset, generation exhaustion, and the empty POP race with the first publication.
- [x] Pass the ownership scoreboard across eight configuration and seed combinations and compare six complete ELF runs against the ISS and strategy oracle. See the [chunk 5 verification record](chunk5_verification.md).

## Chunk 6 - Normalize the receive stream and capture complete frames

Depends on: chunk 5.

Steps:

1. Define an internal stream carrying data, valid-byte information, frame boundaries, and frame error/status. Implement a parameterized representative wide-stream source for simulation.
2. Capture ingress timestamp at the first accepted beat. Specify packing and supported final-beat byte patterns rather than assuming every beat is full.
3. Write bounded frames into allocated slots. The initial accepted envelope is standard untagged Ethernet up to 1514 bytes excluding FCS; slot size is capacity, not the accepted frame limit.
4. On oversize input, drain through end-of-frame without writing out of bounds. On unavailable resources, discard a complete frame and count the overflow.
5. State whether the physical receive source permits backpressure. If it does not, continue draining/dropping safely rather than depending on `ready` to stop the wire.
6. Preserve late MAC error information until validation completes. Publish no CPU descriptor from an unaccepted frame.

Touch/add: `rtl/network/rx_stream_adapter.sv`, `rx_frame_capture.sv`, stream source/checker, and capture tests.

**Done when:** capture is correct across partial final beats, malformed boundaries, oversize frames, MAC errors, bursts, resource exhaustion, and reset. Timestamp boundaries are documented.

- [x] Normalize a configurable FCS-free receive stream and timestamp the first accepted beat in the receive clock domain.
- [x] Write one beat per cycle into an allocated slot. Enforce the 1,514-byte limit and validate full interior beats and partial final beats.
- [x] Drain oversized, malformed, and resource-starved frames through end of frame. Count drops and return any acquired slot.
- [x] Preserve status through the final beat. Hand off a completed slot only after its last write succeeds and the frame has no capture errors.
- [x] Verify burst traffic, concurrent packet reads, late MAC errors, and reset with the real packet store and slot allocator. See the [chunk 6 verification record](chunk6_verification.md).

## Chunk 7 - Validate, frame, and admit real market messages

Depends on: chunk 6.

Steps:

1. Validate Ethernet type, IPv4 version/IHL/length/checksum, fragmentation restrictions, UDP protocol/length, configured feed identity, and UDP checksum behavior including permitted IPv4 zero checksum.
2. Reject and count unsupported VLAN, IP options, IPv6, fragmentation, and inconsistent/truncated lengths. Keep descriptors private until the entire frame is accepted.
3. Parse the MoldUDP64 header and every length-prefixed message with bounded offsets. Handle heartbeat and end-of-session cases explicitly.
4. Check session and 64-bit sequence continuity across all messages before type/symbol filtering. Define duplicate, gap, and partially overlapping packet behavior from the master contract.
5. Validate supported ITCH Add Order length, type, and side. Admit configured stock-locate IDs; supply the preconfigured locate-to-symbol mapping.
6. On a gap, overflow, or required integrity fault, latch the reason, advance the epoch, and disarm ticket generation. Prevent failed frames from partially publishing descriptors.
7. Commit admitted descriptors in feed order through the reservation mechanism from chunk 5. Count filter drops separately from malformed input and integrity faults.

Touch/add: frame validator, MoldUDP64 framer/sequence tracker, ITCH admission logic, and runtime fixtures/oracle inputs.

**Done when:** valid multi-message frames and all specified rejection/integrity cases match the reference. No malformed frame exposes candidate messages or out-of-bounds bytes.

- [x] Validate Ethernet, IPv4, and UDP bounds, checksums, and the configured feed tuple. Count unsupported traffic separately.
- [x] Read captured slots through a checked private port and validate every MoldUDP64 block before publishing any descriptors.
- [x] Account for sequence before filtering. Handle heartbeats, end-of-session, duplicates, gaps, overlaps, and counter exhaustion.
- [x] Validate ITCH Add Order lengths and sides, map configured stock locates, and publish the complete admitted group in sequence order.
- [x] Latch receive faults, advance the integrity epoch, disarm, and require explicit resynchronization after draining pending work.
- [x] Pass the reference replay, atomicity and reset tests, and full NettSend regression. See the [chunk 7 verification record](chunk7_verification.md).

## Chunk 8 - Integrate the receive path, MMIO, and control state

Depends on: chunk 7. Closes G2.

Steps:

1. Connect stream capture, validation, descriptors, packet execution unit, and CPU into a single-clock receive system.
2. Implement the generated MMIO map: ISA version, stable current context, fault/status, queue occupancy, ticket staging, ARM, RESYNC, and telemetry. The proposed local base is `0x40000000`; validate decode against the final memory map.
3. Use aligned little-endian 32-bit register accesses and visible faults for unsupported offsets/subword control writes. Keep packet bytes in network byte order.
4. Default to disarmed. Enforce disarm, drain/discard, configure, advance epoch, clear state, and rearm sequencing. Require explicit resynchronization after a latched feed fault.
5. Add snapshot telemetry so software can read stable 64-bit counters without stalling critical packet storage. Document occupancy high-water marks and counter reset/overflow behavior.
6. Run a complete software message loop on mixed runtime replay. Exercise ordinary-load and PKT access modes with identical descriptors and release behavior.

**Done when:** mixed replay matches the oracle through the complete CPU receive path; fault/recovery behavior is observable; both access modes agree; no queue or ownership assertions fail.

- [x] Connect the capture, validator, and descriptor owner to the TCM CPU. Route the ordinary-load window and `PKT.*` reads through the same slots.
- [x] Implement the full generated CPU-local register map at `0x40000000`. Reject unsupported offsets, access sizes, and write values without side effects.
- [x] Stage configuration while disarmed. Require a drained receive path for `RESYNC` and a separate `ARM` after recovery.
- [x] Expose atomic telemetry snapshots, occupied-release and read-fault counts, and RX queue high-water marks.
- [x] Pass both complete firmware builds on mixed Ethernet replay, gap and overflow recovery, and checksum failure. See the [chunk 8 verification record](chunk8_verification.md).

## Chunk 9 - Implement ticket enqueue and NET.SEND

Depends on: chunk 8.

Steps:

1. Add the provisional eight-entry TX command queue and connect SEND to the serializing mechanism from chunk 4.
2. Snapshot staged side/price/quantity atomically on successful enqueue. Hardware supplies sequence, epoch, symbol, ingress timestamp, and a monotonic ticket ID from trusted context/state.
3. Reject full, disarmed, faulted, invalid-context/epoch, duplicate-trigger, and out-of-limit commands with the documented reason. Increment ticket ID only on success.
4. Return success/failure to the destination register exactly once. A full queue returns failure without waiting indefinitely or silently retrying; the software controls bounded retries.
5. Keep enqueued commands immutable when staging registers change. Drop queued old-epoch commands after a fault/configuration transition and recheck epoch/arm state before launch.

Touch/add: `rtl/network/tx_command_queue.sv`, enqueue gate, MMIO staging, CPU SEND completion, and reference tests.

**Done when:** queue-full, held SEND, staging overwrite, duplicate events, branches/stalls, disarm, epoch change, and reset produce the expected number of unique immutable commands.

- [x] Serialize `NET.SEND` behind older work. Return a single result and suppress attempts from flushed or faulting instructions.
- [x] Snapshot the trusted descriptor fields and software staging into an eight-entry queue. Advance the ticket ID only on success.
- [x] Enforce generation, epoch, read-fault, per-symbol limit, duplicate, and capacity checks with the documented reason priority.
- [x] Flush waiting commands on disarm, end-of-session, or integrity invalidation. Recheck epoch and arm state at the serializer launch boundary.
- [x] Connect SEND reason, TX occupancy, and snapshot counters to MMIO. Verify both complete firmware builds, including a full queue and recovery. See the [chunk 9 verification record](chunk9_verification.md).

## Chunk 10 - Serialize tickets into complete UDP packets

Depends on: chunk 9.

Steps:

1. Serialize the agreed 56-byte version 1 payload with the resolved magic and documented big-endian field layout. Preserve full sequence, ticket ID, and timestamp widths.
2. Construct Ethernet/IPv4/UDP headers from configured laboratory addresses; compute lengths/checksums and define which framing/FCS functions the MAC supplies.
3. Use fixed address configuration for the first demo. Keep ARP behavior explicit at the integration boundary.
4. Honor transmit flow control with stable data/metadata while blocked and correct final-beat valid bytes. Never mix two commands into one frame.
5. Establish a precise serializer-launch boundary. Recheck arm/epoch before that boundary; a frame already launched cannot be recalled.
6. Decode emitted packets with an independent receiver/oracle. Capture first accepted TX beat and correlate it with the triggering descriptor/ticket.

Touch/add: `rtl/network/tx_serializer.sv`, `tx_stream_adapter.sv`, packet receiver/checker, and checksum tests.

**Done when:** every accepted, eligible command emits exactly one correct packet under randomized backpressure, with correct invalidation of commands that have not launched.

- [x] Serialize the 56-byte v1 ticket and prepend Ethernet, IPv4, and UDP headers using static lab addresses. Generate both checksums and cover the UDP computed-zero case.
- [x] Expose a parameterized MAC-facing stream with stable in-flight beats, correct byte masks, and explicit FCS and address-resolution boundaries.
- [x] Consume the command at the accepted SOP boundary. Invalidate candidates before SOP and finish frames that have already launched.
- [x] Record the launch timestamp and ticket identity, and increment TX packet telemetry on the accepted final beat.
- [x] Compare emitted wire bytes and checksums against an independent oracle in the serializer tests and both complete firmware builds. See the [chunk 10 verification record](chunk10_verification.md).

## Chunk 11 - Close the complete simulation and measurement gate

Depends on: chunk 10. Closes G3.

Steps:

1. Run runtime Ethernet replay through the entire design and compare emitted tickets with the software strategy oracle, including messages that should produce no ticket.
2. Include mixed symbols/types, multiple messages per frame, controlled bursts, sequence faults, resource exhaustion, reset, and disarm/resynchronization.
3. Capture t0 first accepted RX beat, t1 validated publication, t2 descriptor current, t3 strategy completion, t4 successful enqueue, and t5 first accepted TX beat. Define strategy completion through an explicit marker or validated trace event.
4. Report validation, queueing, handler, and enqueue-to-egress intervals separately, plus cycles and retired instructions per message.
5. Sweep offered load through saturation. Save minimum/median/p99/maximum latency, sample count and percentile method, relevant-event rate, queue high-water marks, drops, and ticket successes/rejections.
6. Compare ordinary loads and PKT reads with the same runtime bytes, local-memory latency, filtering, strategy, and send mechanism. Keep host parse timing labeled as a microbenchmark.

**Done when:** the full replay agrees with the oracle, mandatory protocol/ownership/fault regressions pass, and the sustainable simulated operating envelope is measured. Do not label stream-interface timestamps as physical wire latency.

- [x] Verify both complete firmware builds against the frame and strategy oracle, including mixed symbols, filtered traffic, burst overflow, and coordinated reset.
- [x] Measure accepted RX SOP, descriptor publication and selection, strategy retirement, enqueue, and accepted TX SOP without adding instructions to the firmware.
- [x] Report per-message latency intervals and retired handler instructions, with sample counts and nearest-rank percentiles.
- [x] Sweep steady and paired arrivals through saturation. Record the tested lossless envelope, receive drop causes, queue peaks, SEND results, and packet goodput.
- [x] Pass the full NettSend regression and save the replay inputs and measurements. See the [chunk 11 verification record](chunk11_verification.md).

## Chunk 12 - Deploy on the board, then run NoC experiments

Depends on: chunk 11 and confirmed board/tool availability. Closes G4 when system evaluation is complete.

Steps:

1. Freeze device, MAC IP/version/port mode, stream format, clocks, reset sequence, FEC, transceiver setup, and supported NoC endpoints. Bring up the vendor MAC example first.
2. Map generic memories/streams into board wrappers. Add verified asynchronous FIFOs where required and synchronize reset release per domain; do not cross multi-bit request buses with independent synchronizers.
3. Run synthesis, lint, CDC/reset checks, and implementation. Inspect inferred memories, resource use, timing paths, constraints, and actual post-route clock/slack.
4. Bring up RX capture, validated receive, CPU processing, and TX in that order. Repeat end-to-end replay and load sweeps on hardware.
5. Evaluate NoC variants in order: A, packet storage/descriptors local with control traffic elsewhere; B, descriptors transported through supported NoC endpoints into a local queue; C, optional payload transport into local storage.
6. Keep parser, strategy, and dataset constant. Run each variant without interference and under reproducible background traffic; separate structural transport latency from contention queueing.
7. Integrate the Linux receive-to-ticket baseline on the board-supported processing system or an explicitly identified alternative platform. Linux application development is a software input; Ethan owns the RTL/control interface it needs.
8. Archive revision, tool/IP versions, dataset hash, replay pacing, clock, resources, timing, load envelope, and latency endpoints. Calibrate MAC/PCS/FEC/transceiver delays before publishing physical wire-to-wire latency.

**Done when:** timing closes on the deployed device, hardware replay agrees with the oracle, and the claimed comparisons have reproducible evidence. Agree separately whether a stream-only demo is acceptable if physical hardware is unavailable.

## Suggested regression targets to introduce

Existing cache commands are listed in the cache report. The table tracks additional targets as they are implemented.

| Target | Introduce with | What it proves |
| --- | --- | --- |
| `test-core-contract` | Implemented in chunk 1 | Retirement, counters, visible faults, stall/redirect behavior, LLVM/reference checks. |
| `test-elf` | Implemented in chunk 2 | Complete ordinary-load executable with synchronous memory and runtime bytes. |
| `test-pkt-v1` | Implemented in chunks 3–4 | Bounded reads, context faults, serialized release, and complete ordinary/custom ELF comparisons. |
| `test-ownership` | Implemented in chunk 5 | Queue and slot generations, references, atomic publication, reuse, and CPU integration. |
| `test-rx` | Implemented in chunks 6–7 | Stream capture, protocol validation, sequence accounting, and descriptor publication. |
| `test-rx-feed` | Implemented in chunk 7 | Complete frame replay through capture, validation, admission, and the CPU packet port. |
| `test-rx-system` | Implemented in chunk 8 | Full CPU and MMIO integration, both real-feed firmware builds, telemetry, and fault recovery. |
| `test-tx` | Implemented in chunk 9 | Serialized SEND, admission priority, immutable queue contents, and invalidation before launch. |
| `test-tx-serializer` | Implemented in chunk 10 | Ethernet/IPv4/UDP bytes, checksums, launch cancellation, and in-flight transmit behavior under stalls. |
| `test-e2e` | Implemented in chunk 11 | Complete firmware replay, coordinated reset, wire-format checks, and open-loop smoke tests. |
| `bench-replay` | Implemented in chunk 11 | Full steady and paired load sweeps, stage distributions, drop counts, and queue occupancy. |

Keep targeted tests fast and run the affected complete executable regression at every integration gate. Re-run the preserved cache suite when shared core/memory contracts change. Extend assertions with each boundary: stable stalled transactions, one response per accepted request, unique retirement/release/enqueue, bounded storage access, and reset suppression of side effects.

## Start here

- [x] Chunk 0: repair the cache path, reproduce baseline results, and freeze the versioned contracts. See the completion checklist and verification report above.
- [x] Chunk 1: validate retirement and add counters/fault visibility. See the completion checklist and verification report above.
- [x] Chunk 2: run the full ordinary-load ELF on synchronous TCM. See the completion checklist and verification report above.
- [x] Chunk 3: implement and verify synchronous bounded packet reads and the ordinary-load view.
- [x] Chunk 4: serialize release and compare both full workloads. The synthetic G1 simulation gate passed.
- [x] Chunk 5: add packet slots and descriptor ownership. The CPU passes with the real packet store and directly injected descriptors.
- [x] Chunk 6: capture bounded receive frames into owned slots and hand them off for validation.
- [x] Chunk 7: validate the configured market-data feed, track sequence and integrity, and publish admitted ITCH descriptors.
- [x] Chunk 8: connect the CPU and MMIO to the receive path and pass the G2 simulation gate with both firmware builds.
- [x] Chunk 9: implement SEND admission, immutable TX command storage, and the guarded launch interface.
- [x] Chunk 10: serialize eligible tickets into complete MAC-stream frames and verify launch and completion.
- [x] Chunk 11: close the G3 simulation gate with checked Ethernet replay and a measured load envelope.

Chunk 12 takes the validated simulation design to the board and measures implemented timing.
