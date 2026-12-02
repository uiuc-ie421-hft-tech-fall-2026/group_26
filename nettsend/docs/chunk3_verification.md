# Chunk 3 verification

Verified December 2, 2026 against baseline revision `b96107d` with the chunk 3 changes applied. Select `cpu_tcm` with `PACKET_V1=1` and connect the typed packet request and response ports to a synchronous backend. The Verilator test uses a synthetic backend with a runtime-loaded message inside a slot, separate bytes around it, request backpressure, and delayed responses.

## Implemented interface

- `PKT.LBU`, `PKT.LHU`, and `PKT.LW` read relative to the current message. The controller adds an unsigned 32-bit base to the sign-extended immediate at wider precision. It rejects missing context, negative sums, overflow, and fields crossing the message boundary before issuing a backend request.
- The backend accepts `pkt_req` on `pkt_req_valid && pkt_req_ready` and holds `pkt_rsp` with `pkt_rsp_valid` until `pkt_rsp_ready`. Payloads carry the full 64-bit context generation. The controller permits one request at a time, stalls the owning instruction, then forwards the result through the normal writeback path. It enforces zero extension on narrow reads.
- Invalid reads return zero and latch the first sticky packet read fault. A stale reply or a context change after capture causes a visible internal core fault. The controller compares the generation again when supplying the result. Reset cancels outstanding work. `pkt_release_complete` clears sticky status after a release accepted by the future owner. Keep the selected descriptor stable while a transaction is active and reset the backend with the CPU.
- The ordinary-load view at `0xAAAB7000–0xAAAB7800` routes CPU loads through the same controller and message backend. It requests only the active bytes and reconstructs the little-endian CPU lanes. The linker reserves the full 2 KiB slot before the stack. Ordinary software assembles unaligned network fields from byte loads after checking field bounds. Each individual ordinary load is checked separately.
- Both paths see the same descriptor valid bit, length, and read fault. Aligned 32-bit reads of ISA version, STATUS, and message length at `0x40000000`, `0x40000004`, and `0x40000008` expose the implemented packet metadata. Writes and subword accesses fault. The STATUS sticky bit mirrors `pkt_read_fault`. `PKT.VALID` and `PKT.LEN` read the same context.
- For version 1 firmware, define `NETTSEND_PACKET_V1`. Also define `SPOT_PKT_ISA` to select custom field reads. Pass offsets for the loaded message format. The chunk 2 fixture parser uses its original frame offsets. The version 1 core validates encoding restrictions and traps on POP and SEND until their completion paths are added.

## Reproduce

```sh
make test-pkt-v1
make test check riscv
```

| Check | Result |
| --- | --- |
| V1 RTL lint | Passed with loop, latch, width, and multi-driver checks enabled |
| RTL against the instruction-set simulator | 48 scenarios × four delay seeds, 192 matching runs |
| Backend requests | 164 accepted requests matched independent offset and width expectations |
| Bounds and data | All read widths at all four byte alignments, exact end and crossing cases, missing and empty context, negative and overflowing offsets, full 2 KiB slot, and poisoned upper bits on narrow reads |
| Timing and faults | Delayed request/response, reset during each, sticky clear, stale reply, context change after capture, malformed encodings, and older data-bus fault priority |
| Shared ordinary-load access | Byte, halfword, and word results, status, signed loads, and write/alignment faults checked against the same message reference |
| Existing regression | 232 core contract, 160 pipeline, 80 cache integration comparisons, eight full ordinary-load ELF inputs, and the existing smoke, MMIO, and support tests passed |

Each packet run compares the full retirement trace, the backend request list, and fault and status state. The backend rejects any attempted access outside the selected message. A separate RISC-V compilation check confirmed that the C helpers compile in both version 1 modes and emit ordinary loads or the expected custom-0 encodings. Evidence is in `sim/obj_chunk3/regression.log` and `sim/obj_pkt_v1/`.

Chunk 4 covers CPU-serialized release and the paired full-workload comparison. Chunk 5 adds the hardware packet store and descriptor ownership. The current verification uses synthetic message storage in simulation.
