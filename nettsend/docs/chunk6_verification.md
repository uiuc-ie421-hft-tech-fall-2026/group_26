# Chunk 6 receive capture

Verified December 3, 2026 against `a823fdf` with the chunk 6 changes applied. The generic receive stream writes complete frames into the chunk 5 packet owner and hands their slot tokens to validation.

## Stream and capture contract

- Drive `s_valid`, `s_sop`, `s_eop`, `s_data`, `s_keep`, `s_mac_error`, and `s_status` in one receive clock domain. `s_ready` is high outside reset, so the source can deliver a beat every cycle. A frame may have idle cycles between valid beats. The board and its physical MAC flow control remain to be selected.
- Present FCS-free bytes in wire order, with the earliest byte in bits 7:0. A nonfinal beat requires all byte lanes. A final beat requires a nonempty contiguous mask starting at lane zero. A one-beat frame carries both markers. A missing start or nested start rejects the sequence through the next end marker. Capture bounds frame length at 1,514 bytes. Chunk 7 checks minimum protocol headers, untagged framing, checksums, and feed contents.
- On the first accepted beat, sample `timestamp` and attempt allocation. The owner accepts the first aligned write on the same edge as allocation. Later writes use the same slot and generation and advance by the beat width. Set `rx_frame_capture.DATA_BYTES` and `packet_ownership.WRITE_BYTES` to the same power-of-two value from 4 to 64 bytes. The default receive width is 16 bytes; existing direct writers default to 4 bytes. Set the slot size to a multiple of the write width. Timestamp units follow the supplied timebase.
- If allocation, the completed-frame record, or the discard path is unavailable at frame start, drain the whole frame and count an overflow. A denied packet write also causes an overflow. A rejected frame retains any acquired slot until discard acceptance. Oversize or malformed beats cannot write memory, and no later beat can restart capture inside a dropped frame.
- OR status and MAC errors across valid beats. The physical MAC shim must attach its final error indication by the presented end beat. After a clean final write, hold the completed record stable until `frame_valid && frame_ready`. That handshake transfers the filling slot to validation, which can later reserve a descriptor group or discard the slot. Capture publishes no CPU descriptors.
- The 64-bit counters saturate and reset to zero. `frames` counts consumed end markers, `captured` counts clean records, and drop counters identify the reasons present at end of frame. Reasons can overlap. `drop_fault` reports the version 1 fault bitmap for that cycle. Coordinated reset cancels any partial frame, completed handoff, and pending discard.

## Checks

```sh
make test-rx
make -j 3 test check riscv
```

- Strict Verilator lint and the assertion-enabled scoreboard passed for 4-, 16-, and 64-byte beats at four seeds each. The suite checked 1,452 frame outcomes, 69,120 accepted writes, and 258,443 CPU-port read responses. It verified every legal final byte count at those widths, exact payload contents, unaligned bank crossings, and concurrent receive writes and CPU reads.
- Directed cases exercised 1,514 and 1,515 bytes, a frame longer than 65,536 bytes, zero and sparse masks, missing and nested start markers, MAC errors on an interior beat or final beat, blocked allocation, blocked handoff, rejected writes, held discards, back-to-back frames, and reset during capture, handoff, and discard. Released capacity during a dropped frame could not admit its suffix.
- The scoreboard used the real allocator, packet banks, and descriptor queue. It checked the captured metadata before supplying test descriptors for CPU-port reads. The complete regression also passed the existing version 1 ELFs, ownership, pipeline, cache, legacy benchmark, and host checks.

Local evidence is in `sim/obj_rx/regression.log`. Chunk 7 adds the actual validator and its private access to the captured frame. Board-specific MAC integration and FPGA timing are later verification steps.
