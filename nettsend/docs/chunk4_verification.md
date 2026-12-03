# Chunk 4 verification

Verified December 2, 2026 against baseline revision `ba1d0a1` with the chunk 4 changes applied. G1 is complete in simulation using synchronous local memory and synthetic message contexts.

## Release and workload

On `PACKET_V1=1`, `PKT.POP` drains older MEM and WB work, captures the current 64-bit generation, and holds `pkt_release_valid` with its payload until the owner raises `pkt_release_ready`. That edge completes the release and allows POP to advance. Younger operations wait behind it. The retirement trace records the accepted handshake. An occupied release advances the synthetic owner and clears the packet read fault. An empty POP completes without advancing the owner or clearing the no-context fault. Reset cancels an unaccepted release. If the owner changes context during a stalled release, the core cancels the request and raises a visible internal fault.

The CPU leaves descriptor advancement to the owner. The synthetic owner used here increments its head and generation only after an occupied release. The sequence and ingress timestamp are available as low and high 32-bit MMIO words so firmware can read both halves while holding the same message. The serial drain also applies to the SEND encoding. SEND still faults until the enqueue interface is implemented in chunk 9. Its opt-in C wrapper and POP both carry compiler memory clobbers.

The two complete version 1 ELFs run the same C strategy on identical runtime messages. This comparison strips the Ethernet, IP, and UDP bytes from the existing synthetic Add Order fixture. The resulting 10-byte body contains type, side, price, and quantity. Both builds validate lengths, apply the same book updates, and release each message, including rejected messages. The ordinary build reads fields through the mapped message window. The custom build reads fields using `PKT.LBU` and `PKT.LW`.

## Measurements

The region runs from the first `rdcycle` sample before the replay loop to the second after the empty check. It includes validity and length checks, parsing, strategy work, and all release handshakes. Clock edges and retirements are counted independently in the testbench. Cycle values from the firmware must match that reference.

| Batch | Messages | Ordinary cycles / instructions | Custom cycles / instructions |
| --- | ---: | ---: | ---: |
| Empty | 0 | 18 / 6 | 17 / 5 |
| Single bid | 1 | 3,963 / 1,171 | 3,889 / 1,155 |
| Mixed valid and rejected | 9 | 24,195 / 7,146 | 23,661 / 7,028 |
| All rejected | 4 | 450 / 117 | 312 / 87 |

These are the fixed-latency runs with injected stalls disabled. For the mixed batch across four seeded stall schedules, ordinary loads took 65,182–65,585 cycles and custom reads took 64,051–64,306 cycles. The simulation applies the same delay rules to both modes and uses a shared packet backend. Each executable can encounter different per-instruction delays as its instruction stream changes. These cycle counts characterize this simulated workload and its memory models. Board timing and receive-to-ticket measurements are later gates.

## Checks

Run from `nettsend/`.

```sh
make test-pkt-v1
make test check riscv
```

- 224 directed RTL/reference runs passed across 56 scenarios and four seeds. The checker matched 196 backend reads and 64 release handshakes against the ISS. The release tests include older stores and faults, delayed custom and ordinary read responses, wrong-path POP, consecutive and empty POP, stale generation, and reset during a stalled release. The wrong-path test confirms the squashed POP actually arrives at the fetch response interface.
- 40 complete ELF runs passed across four batches, two access paths, and five delay settings. They matched full retirement traces, actual read and release events, and the final 32 KiB of DTCM against the ISS. A separate strategy oracle checked counts, parsed fields, best prices, and all bid and ask levels. The compiled instruction audit confirmed that both binaries use the same POP encoding and only the custom ELF uses custom field reads.
- The prior regression passed for 232 core-contract, 160 pipeline, 80 cache-integration, and eight legacy ELF runs. Strict version 1 lint, host checks, and firmware builds passed. A separate RV32 compilation check confirmed the opt-in SEND wrapper emits its encoding after a staging store and before POP.

Local evidence is in `sim/obj_chunk4/regression.log` and `sim/obj_pkt_v1/comparison.csv`. Individual runtime inputs, traces, and memory dumps are under `sim/obj_pkt_v1/workload/`.
