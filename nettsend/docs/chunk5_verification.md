# Chunk 5 verification

Verified December 3, 2026 with the chunk 5 changes applied to merge `d2b79c7`. The default configuration has four 2,048-byte slots and a sixteen-entry descriptor queue. The testbench supplies frames and validated descriptors directly to the owner.

## Merge review

The merge combined the RTL branch (`e5eefc0`) and `main` (`34873bd`). Conflict markers prevented Make from parsing the build. The merged pipeline had duplicate CSR handling, and the incoming ISS changes suppressed comparisons for some CSR-dependent values. The firmware also called benchmark helpers that its source no longer defined.

The build now includes the cached benchmark and the version 1 TCM tests. The cached workload uses its own firmware and resolves the mailbox location from the linked ELF. Both benchmark modes check the complete retirement trace using separately sampled counters. The custom mode also samples the feeder availability seen by each executed `PKT.VALID` so the ISS can model when frames arrive. Generated latency results go under `sim/obj_bench/`.

The legacy feeder caps its write pointer while draining oversized frames and discards them at `tlast`. It widens its read address to prevent offset wraparound. The smoke test checks reset, discard, capture of the next valid frame, and a read that would have wrapped.

## Producer and CPU handshakes

1. Accept `alloc_valid && alloc_ready` to obtain the slot index and generation. Write from offset zero using 32-bit aligned beats whose earliest byte is in bits 7:0. The valid byte lanes must be a nonempty contiguous prefix. A partial beat ends the writable prefix.
2. Once a frame and its candidate count are known, request a reservation with the same token and the number of descriptors. A successful reservation seals the slot and reserves room for the whole group. Hold a pending request stable until it is accepted. To drop a frame while filling, use the discard channel before requesting a reservation. An accepted invalid request reports an error and leaves the owner state unchanged.
3. Stage each descriptor with the matching slot token and a nonzero range inside the initialized bytes. Descriptors staged at the unpublished queue tail stay private until the complete group commits. Commit publishes the entire group on one edge. Abort discards the reservation and its frame. A zero-descriptor commit frees the slot after upstream sequence accounting. An explicit discard frees a slot that is still being filled.
4. Connect the version 1 CPU request, response, release, and context ports to `packet_ownership`. The head retains its slot and metadata until release. Four synchronous byte banks serve an unaligned 1-, 2-, or 4-byte read and can concurrently write a different slot. Data is assembled in network byte order as defined by the version 1 interface.
5. An accepted read retains the head through response consumption. An accepted occupied POP releases one reference. Only the last reference returns the slot to the allocator. An empty POP completes against the empty context even if the first group commits on that edge. Stale releases and reads cannot affect a later owner. The owner refuses generation wrap and raises a sticky exhaustion flag. Reset clears transactions, reservations, and ownership together.

## Verification

```sh
make test-ownership
make -j 3 test check riscv
```

- Strict ownership lint and RTL assertions passed. The directed and randomized scoreboard checked both the default configuration and three slots with a five-entry ring, across four seeds each. It compared 4,662 packet read results and exercised unaligned access, slot reuse, reference retention, full queues, wraparound, simultaneous operations, stalled responses, stale tokens, abort, and reset.
- A separate near-wrap simulation verified slot and context generation exhaustion. A CPU integration test fired an empty POP and the first publication on the same edge, then verified the new message was read and released normally.
- Both complete version 1 ELFs passed with the real store and queue for empty, one-message, and nine-message batches. The checker compared the retirement trace, read and release transactions, and final DTCM against the ISS. The strategy oracle independently checked book updates. The nine-message batch took 24,115 cycles and 7,146 retirements with ordinary loads and 23,629 cycles and 7,028 retirements with custom packet instructions.
- The cached benchmark passed ten seeds for each of its two modes. Every run processed 32 frames and matched the reference retirement trace. The rest of the firmware, host, pipeline, cache, and synthetic packet regressions passed.

Local evidence is in `sim/obj_chunk5/final-regression.log`, `sim/obj_owned/comparison.csv`, and `sim/obj_bench/latency_results.md`. Chunk 6 connects the receive stream and frame capture. FPGA memory inference and timing remain board verification work.
