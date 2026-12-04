# Chunk 8 CPU receive integration

Verified December 3, 2026 against `df3c422` with the chunk 8 changes applied. The G2 simulation gate runs real Ethernet frames through capture, protocol validation, descriptor publication, the TCM CPU, and software release.

## MMIO and recovery

- `nettsend_rx_system` connects the version 1 TCM CPU and `rx_feed`. The 4 KiB register range starts at `0x40000000`. The linker maps ITCM to `0xaaaaa000`, DTCM to `0xaaab0000`, and the ordinary message view to `0xaaab7000`. Ordinary packet loads and `PKT.*` use the same descriptor and storage.
- Register accesses use aligned 32-bit little-endian words. Descriptor fields remain stable through release and return zero when the queue is empty. Invalid register accesses raise precise CPU faults. Successful writes take effect on the response edge, and reset cancels pending effects.
- The external control port stages a feed tuple, stock-locate map, and starting sequence while disarmed. A legal `RESYNC` applies that configuration only after capture, validation, and the descriptor queue have drained. It advances epoch, clears the sticky feed fault and ticket staging, and leaves the feed disarmed. Firmware explicitly arms afterward. A faulted or closed feed refuses ARM. The replay driver stops ingress between rounds and stages a different 64-bit sequence for recovery.
- The snapshot anchor is `RX_FRAMES_LO`. Its acceptance edge samples the live counters and the current RX high-water mark together. Later reads use the held copy. The RX frame counter counts consumed frame ends. Accepted frames count successfully handled data frames, including all-filtered data. Malformed frames combine capture format, oversize, and MAC faults with parser length and checksum failures, once per affected frame at each stage. Sequence faults sum gaps, partial overlaps, and session faults. Released messages count occupied release handshakes. Read faults count each completed faulting packet read, including repeated attempts.
- Counters and RX high-water marks survive `RESYNC` and clear on reset. They saturate at 64 bits. The TX registers expose reset values pending chunk 9. Part 8 applies the replay strategy through side, price, and quantity staging.

## Verification

```sh
make test-rx-system
make -j 3 test check riscv
```

- Strict RTL lint and 102 directed MMIO checks passed. They covered all implemented register classes, invalid access, coherent snapshots across a low-word rollover, saturation, high-water marks, and cancellation on reset.
- Nine CPU fault cases verified precise faults and suppression of younger writes. A separate CPU program checked that two faulting reads through the custom and ordinary paths incremented telemetry twice and that an empty POP released zero messages.
- The ordinary-load and custom firmware passed 24 complete ELF runs across four scenarios and three pacing seeds. The reference checked 150 released messages and 1,050 packet read requests, including descriptor identity, ingress timestamp, symbol order, parsed fields, staging writes, software counters, and MMIO telemetry. Both builds matched on the same raw input bytes. Recovery tests showed successful explicit resynchronization after a sequence gap and a receive burst overflow. A bad UDP checksum disarmed the feed and incremented the malformed count.
- The full NettSend regression passed the prior CPU, firmware, capture, validator, packet ownership, host, cache, and benchmark suites.

The measured interval begins after ARM and ends when firmware observes terminal status. It includes polling, receive pacing, parsing, staging, and release. The seven-message mixed case took 2,313–2,317 cycles and 671 instructions with ordinary reads and 1,912–1,933 cycles and 558–563 instructions with custom reads across the tested seeds. These are simulation measurements. FPGA timing and sustained-load characterization are later gates.

Artifacts are under `sim/obj_rx_system/`, including `regression.log`, `comparison.csv`, and per-run frame inputs, traces, and memory dumps.
