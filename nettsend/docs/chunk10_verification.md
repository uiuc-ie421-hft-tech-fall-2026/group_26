# Chunk 10 Ethernet/UDP ticket serialization

Verified December 3, 2026 against `4f2d29d` with the chunk 10 changes applied. The integrated system exposes a MAC-facing transmit stream and a launch event carrying the command and its full-width launch timestamp.

## Wire format and timing

- Each frame carries 14 bytes of Ethernet II, 20 bytes of IPv4, eight bytes of UDP, and the generated 56-byte NTSD version 1 ticket. The IPv4 total length is 84 bytes. The UDP length is 64 bytes. Numeric ticket fields are in network byte order, and the configured eight symbol bytes are emitted in wire order.
- The IPv4 header uses IHL 5, protocol 17, DF set, and identification zero. The serializer computes the IPv4 header checksum and UDP checksum over the IPv4 pseudo-header, UDP header, and payload. A computed zero UDP checksum is written as `0xffff`.
- The default static lab tuple uses MAC addresses `02:00:00:00:00:01` and `02:00:00:00:00:02`, IPv4 addresses `192.0.2.1` and `192.0.2.2`, UDP ports `18000` and `18001`, and TTL 64. `TX_NETWORK` sets these at elaboration. The deployment configures the destination MAC directly. The MAC supplies preamble, start delimiter, FCS, and interframe gap. A 98-byte frame already satisfies Ethernet's minimum frame length.
- The single-clock sink asserts `m_ready` before SOP to advertise capacity for the first beat. The serializer keeps the command private during checksum preparation and while waiting for that credit. Disarm or an epoch mismatch can cancel it in either state. At accepted SOP, `tx_launch` marks the queue consumption edge and reports the command and the supplied 64-bit clock value. Once launched, the serializer keeps beat data, byte enables, and framing stable under backpressure and finishes the frame even if eligibility changes.
- Bytes occupy the low lanes in stream order. The final beat uses a contiguous low-lane byte mask. A coordinated reset cancels an in-flight frame. The `TX_PACKETS` snapshot counter advances only on an accepted EOP. Control-state resynchronization waits for the serializer to drain.

## Checks

```sh
make test-tx-serializer
make test-rx-system
make -j 3 test check riscv
```

- The independent wire oracle compared 519 complete frames across five beat widths, two network tuples, and three seeds. It checked exact frame bytes, both checksums, computed-zero encoding, upper sequence and timestamp bits, symbol byte order, and final masks. The width matrix included an exact final beat and a single-beat frame.
- The serializer tests covered 531 launch handshakes and 1,684 blocked beat cycles. They exercised disarm before SOP, an epoch change during checksum preparation, disarm and an epoch change after launch, pre-launch reset, and reset of a partial frame.
- The full receive-to-transmit replay passed 36 complete ELF runs across both CPU access modes, six scenarios, and three seeds. The oracle checked 30 emitted packets and correlated them with their accepted SOP events. One scenario held an in-flight packet through a real receive sequence fault and verified that it completed once. Blocked commands discarded on a gap or session close produced no packet. The integrated checks compared MMIO TX packet counts with completed frames at snapshot time.
- The complete NettSend regression passed, including the prior packet ownership, CPU, feed, SEND, firmware, and cache suites.

Local evidence is in `sim/obj_tx_serializer/regression.log`, `sim/obj_tx_serializer/bytes_*/`, and `sim/obj_rx_system/`. G3 load sweeps and latency distributions follow in chunk 11. Physical MAC integration and timing follow on the board.
