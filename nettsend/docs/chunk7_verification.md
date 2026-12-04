# Chunk 7 market-data validation

Verified December 3, 2026 against `78d8740` with the chunk 7 changes applied. The single-clock `rx_feed` wrapper connects stream capture, the validator, and the descriptor owner through to the CPU packet ports. The receive testbench drives Ethernet frames and checks the resulting descriptors and packet reads.

## Frame and sequence contract

- Accept FCS-free untagged Ethernet with IPv4 IHL 5, no fragmentation, and UDP. Require consistent captured, IP, and UDP lengths. Check the IPv4 header checksum and each nonzero UDP checksum, including the pseudo-header and final odd-byte padding. A transmitted IPv4 UDP checksum of zero is allowed. Count unsupported EtherTypes, VLANs, IP options, fragmentation, and other IP protocols separately from traffic whose IPv4/UDP tuple differs from the configured feed.
- A configuration supplies the source and destination IPv4 addresses and UDP ports, the ten-byte session, an explicit first expected sequence, and enabled stock-locate entries. Check session and the 64-bit sequence interval before filtering. Frames wholly behind the expected sequence are duplicates. A start ahead of the expected sequence is a gap. A data interval beginning behind it and ending beyond it is a partial overlap. The end of a valid data interval becomes the next expected sequence only after successful publication or a zero-admission discard.
- A heartbeat carries message count zero. End of session carries count 65,535. Both contain the next expected sequence and require an empty block area. A stale control packet is a duplicate while the session is open. A matching end-of-session packet closes the session and disarms. Each repeated matching end marker is accepted without a sequence change. Other packets for the closed session fault until resynchronization. [Nasdaq MoldUDP64 specification](https://www.nasdaqtrader.com/content/technicalsupport/specifications/dataproducts/moldudp64.pdf)
- Bounds-check each two-byte length and its complete block. A zero-byte block is invalid for this ITCH feed because it lacks a message type. Verify type A is exactly 36 bytes with side B or S, even when its stock locate is unselected. Other well-framed types and unselected locates consume sequence and increment the filter counter. The configured mapping supplies the descriptor symbol, with the first byte in bits 7:0. [Nasdaq TotalView-ITCH 5.0 specification](https://www.nasdaqtrader.com/content/technicalsupport/specifications/dataproducts/NQTVITCHSpecification_5.0.pdf)
- Read the slot by generation and initialized-byte bounds before sealing it. The validator walks the header, optional UDP checksum, and message blocks with sequential requests. Its read port alternates with CPU requests under contention. When validation succeeds, reserve the whole group, stamp the common acceptance time on the reservation edge, and publish every descriptor together. A late receive fault during staging aborts the reservation. If the whole group cannot fit, discard the frame and report overflow.

## Fault and recovery

Capture and validator faults share the version 1 reason bitmap. The first fault in an incident disarms and advances the epoch. Further faults accumulate until reset or explicit resynchronization. The validator discards incoming frames while faulted. Previously published descriptors remain available for release under their original epoch. A configuration handshake requires disarm, idle capture and validator, and an empty descriptor queue. It installs the next sequence and symbol table, advances the epoch, clears the fault, and leaves the feed disarmed until armed explicitly. Sequence and epoch exhaustion block rollover. This implementation leaves rate characterization, MMIO snapshot/command handling, and real CPU firmware replay to the following gates. The local baseline policy is in the [architecture master](Architecture_Master.pdf).

## Checks

```sh
make test-rx-feed
make -j 3 test check riscv
```

- The independent Python replay passed 2,772 state and counter checkpoints, compared 2,000 descriptors in sequence order, and checked 24,144 CPU-port responses. It exercised 4-, 16-, and 64-byte receive beats at four seeds each, including a non-power-of-two five-entry descriptor queue. It checked all descriptor metadata and packet contents, observable CPU/validator contention, and one staged abort per run.
- Directed cases covered exact and oversized frame lengths, odd UDP payloads, UDP checksum omission and corruption, bad IPv4 checksums, unsupported protocols, foreign feeds, malformed and truncated blocks, filter-only data with a full descriptor queue, and a MAC error on the last staging beat. They also checked capture and descriptor overflow, session and sequence faults, explicit resynchronization, reset with private staged descriptors, and sequence and epoch limits.
- The ownership suite also checked private read bounds, stale tokens after slot reuse, and a held private response. The full regression passed the chapter 6 capture scoreboard, both existing version 1 ELF paths, the pipeline and cache suites, host checks, and the cached benchmark.

The local regression log is `sim/obj_rx_feed/regression.log`. Generated replay inputs are under `sim/obj_rx_feed/`. The sequential parser was verified in simulation with burst-drop behavior. FPGA timing and sustainable receive throughput remain measurement work.
