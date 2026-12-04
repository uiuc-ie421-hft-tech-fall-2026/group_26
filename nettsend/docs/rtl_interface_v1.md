# RTL interface decision record: version 1

Status: frozen for implementation on November 8, 2026. Owner: Ethan (all RTL).

This records the version 1 decisions against sections 3–10 of the architecture master. The integrated TCM system implements the message-relative packet interface and SEND. The cached starter runs the legacy frame-relative ISA. [Architecture master](Architecture_Master.pdf)

## Single source and compatibility

- Source: [`../contracts/nettsend_v1.json`](../contracts/nettsend_v1.json).
- Generator: [`../tools/gen_contract.py`](../tools/gen_contract.py).
- RTL: [`../rtl/pkg/nettsend_v1_pkg.sv`](../rtl/pkg/nettsend_v1_pkg.sv), package `nettsend_v1_pkg`.
- Software: [`../sw/nettsend_v1.h`](../sw/nettsend_v1.h).
- Run `make contract` after an intentional schema change; `make contract-check` is read-only and rejects missing/stale outputs. Both generated files carry the schema hash.
- Internal structs are packed RTL signals. Their bit layout is neither a C struct ABI nor a network encoding. Software consumes generated constants and the MMIO/wire contracts below.
- Capacities are initial implementation defaults, not post-route results. Parameter changes must preserve the fixed field widths and be validated; deployed capacity discovery is a later control-interface task.
- Incompatible changes to instruction semantics, descriptor interpretation, errors, or wire layout require a version change. Track the starter separately as legacy version 0; it does not currently implement an ISA_VERSION register.

## Default capacities and clocks

| Resource | Version 1 default |
| --- | --- |
| Instruction TCM | 16 KiB synchronous memory |
| Data TCM | 32 KiB synchronous memory |
| Frame storage | Four 2048-byte slots |
| Accepted frame envelope | At most 1514 bytes excluding FCS; untagged Ethernet, IPv4 IHL 5, unfragmented UDP |
| Descriptor queue | Sixteen entries |
| TX command queue | Eight entries |
| Local MMIO | 4 KiB at `0x40000000` |
| Reset PC | `0xAAAAA000` |
| Clocking | One clock for initial integration; synchronous active-high reset |

TCM address regions, linker split, and the ordinary-load message mapping are deliberately implemented together in chunks 2-3. The current single-RAM linker map remains unchanged in chunk 0. A frame slot's 2048-byte capacity does not authorize accepting 2048-byte Ethernet frames.

## Version 1 ISA

Custom opcode is `0x0B`, I-type encoding. Read offsets are relative to the first byte of the current ITCH message, not the Ethernet frame or UDP payload.

| funct3 | Operation | Completion |
| --- | --- | --- |
| 0 | PKT.LBU (legacy spelling PKT.LB) | Unsigned byte read |
| 1 | PKT.LHU (legacy spelling PKT.LH) | Unsigned big-endian halfword read |
| 2 | PKT.LW | Big-endian word read |
| 3 | PKT.VALID | 1 if a current accepted message exists; otherwise 0 |
| 4 | PKT.LEN | Current message length; otherwise 0 |
| 5 | PKT.POP | Serialized release; rd must be x0 |
| 6 | NET.SEND | Serialized attempt; rd receives 1 on enqueue success, otherwise 0 |
| 7 | Reserved | Visible illegal-instruction fault |

VALID, LEN, POP, and SEND require rs1=x0 and imm=0. Reads permit arbitrary register offsets and signed imm12. Compute their sum with overflow/sign checks before narrowing to the 32-bit request offset. Reject absent context, negative/overflowing offsets, and fields extending past message length. Unaligned packet fields are supported; this does not add misaligned ordinary-memory support.

Invalid reads return zero and latch the selected message's read fault. Error priority is: no context, negative sum, arithmetic overflow, out-of-bounds field, stale generation. An invalid opcode/operand encoding instead faults visibly and must not issue a read, release, or enqueue. Until privileged traps exist, the core's visible fault/halt interface is the completion policy. No partial architectural side effect may precede that fault.

## Transaction rules

All handshakes occur on the rising clock edge with reset low. For a channel with valid/ready, acceptance is `valid && ready`; hold valid and every payload field stable while backpressured. Payload structs exclude valid/ready signals.

### Packet read

The packet-read controller, shared ordinary-load view, and three read-only metadata registers are implemented in chunk 3. See [chunk 3 verification](chunk3_verification.md) for the active RTL mode and integration details.

- Request: `pkt_req_valid`, `pkt_req_ready`, and `pkt_request_t` (64-bit context generation, checked 32-bit offset, width encoded as byte count 1/2/4).
- Response: `pkt_rsp_valid`, `pkt_rsp_ready`, and `pkt_response_t` (matching generation, 32-bit data, and fault reason).
- Permit at most one accepted read awaiting a consumed response. There is exactly one response per accepted request unless reset cancels it. No combinational same-cycle response is required or permitted in the initial synchronous implementation.
- Hold response valid/data/error until consumption. The CPU holds the owning instruction and captures the result once; do not reissue a request while that instruction stalls.
- Nonzero response fault implies data=0. The packet unit/CPU latches the per-message fault even if software reads a later valid field. Fault clearing occurs only at release/reset.
- A response with the wrong generation cannot update a register or be interpreted as a result for a newer message. Discard it, flag the stale-context fault, and halt/fault the pending transaction visibly rather than waiting forever.

### Release

Chunk 4 implements this handshake on the version 1 core and checks it with a synthetic descriptor owner. The owner holds the selected generation and valid state, including the empty state, until the request is accepted. If the owner violates that contract, the core withdraws the stale request and raises an internal fault. See [chunk 4 verification](chunk4_verification.md).

- The core offers an eligible empty POP in its first cycle. The chunk 5 owner may accept it on the same edge that publishes the first descriptor. The POP completes against the old empty context and publication creates the new context. If the empty POP stalls, publication waits for acceptance. See [chunk 5 verification](chunk5_verification.md).
- Request: `release_valid`, `release_ready`, and `release_request_t` (context generation).
- Acceptance is the release completion point; there is no separate release response. Issue only after older work has drained and prevent younger message/command operations from overtaking it.
- For the matching current context, advance the descriptor once, clear its read fault, advance context generation, and release one slot reference. An empty release is an accepted no-op with no storage or generation effect.
- A stale-generation release cannot release the new head; report an internal/context fault. A flushed instruction creates no release. Once accepted, the operation cannot be replayed, even if retirement waits for another stage.

### Send

- Attempt: `send_valid`, `send_ready`, and `send_request_t` (generation and staged side/price/quantity).
- Result: `send_rsp_valid`, `send_rsp_ready`, and `send_response_t` (generation, success, reason). One attempt may await one consumed result; responses are held stable like read responses.
- `send_ready` indicates capacity to accept/evaluate an attempt, not TX queue space. A full TX queue must complete the attempt with SEND_FULL, not stall indefinitely. The enqueue decision, including any successful atomic snapshot, occurs once on attempt acceptance; the later response reports that decision.
- Drain older instructions/staging stores before accepting SEND; block younger message/command operations until the attempt is resolved. A flushed SEND must never be presented as valid.
- Rejection priority: disarmed/feed-fault, bad context (including sticky read fault or wrong epoch/generation), limits, duplicate, full queue. Reason codes remain 0 success, 1 full, 2 disarmed, 3 bad context, 4 limits, 5 duplicate, independent of priority.
- Hardware supplies trigger sequence, epoch, symbol, timestamp, and ticket ID. Software supplies only staged side/price/quantity. Snapshot all fields on enqueue; advance ticket ID only on success. The duplicate-trigger guard is keyed by epoch plus sequence, and a failed attempt does not consume that identity.
- Pop does not cancel a command already accepted into the TX queue. Recheck arm/epoch before serializer launch; discard obsolete commands. Define launch as the first accepted beat handed to the downstream frame transmitter; after launch, finish that frame even if disarmed.
- A response's generation identifies the completed attempt. It remains valid for that attempt even after subsequent context changes; never reinterpret a result as another SEND.
- The active stock-locate entry supplies inclusive upper bounds for price and quantity. Both fields must be nonzero. The queue tracks the highest successfully enqueued sequence for the active epoch. RX publication is in increasing sequence order, so another SEND at or below that sequence is rejected as a duplicate.
- The serializer consumes the internal queue command on the first accepted MAC-stream beat. While a command waits, its fields stay stable. Disarm, observed feed fault, session close, or an epoch mismatch withdraws the offer and clears the waiting queue. Accepted SOP transfers ownership to the serializer through the final beat. See the [chunk 10 verification record](chunk10_verification.md).

## Context, storage, and reset

`message_descriptor_t` includes an 8-bit slot ID, 64-bit slot generation, 16-bit message offset/length, full 64-bit feed sequence, 32-bit epoch, message type, stock locate, eight symbol bytes, ingress/acceptance timestamps, and status. `message_context_t` adds current validity and a 64-bit context generation. Slot generations identify backing storage; context generations identify a CPU-visible selection. They are distinct counters.

Descriptors are published only after full-frame validation and complete-frame resource reservation. The current descriptor and bytes remain stable until accepted release. A shared frame slot is recycled only when its final admitted-message reference is released. A zero-admission frame is recycled after sequence accounting.

Each change of selected context advances its generation. Empty release does not. Advance a slot's generation on reuse. Generations, epochs, and ticket IDs must not silently wrap: disarm and latch a generation/internal fault before exhaustion. A coordinated reset/resynchronization may restart counters only after old requests, responses, descriptors, and commands have been discarded so no identity can alias live work.

Reset suppresses all acceptance/enqueue/release pulses, cancels pending requests/responses in both endpoints, clears queues/reference ownership/status, and returns disarmed. A request accepted before reset has no response obligation afterward. Multi-clock wrappers must flush both FIFO directions with coordinated reset; unilateral endpoint reset while its peer continues is unsupported until a verified reset protocol exists. Synchronize reset release in each eventual clock domain.

Fault reason enums and feed-fault bitmap constants are generated. Unsupported-but-valid traffic is counted/filtered; it is not automatically a feed-integrity failure. Gaps, resource overflow, overlaps, configured-session violations, and required validation failures disarm ticket production as specified by the receive contract. Reconfiguration requires disarm, discard/drain, epoch advance, state clear, and explicit rearm; a sticky feed fault additionally requires RESYNC.

## Receive frame capture

The generic single-clock receive source presents FCS-free bytes with explicit start and end markers. The first wire byte occupies bits 7:0. Nonfinal beats require every lane, and a final beat requires a nonempty contiguous prefix. The capture consumes every valid beat outside reset. Select the same width on capture and packet storage. The default receive beat is 16 bytes.

Ingress time is the 64-bit receive-clock timestamp on the accepted start beat. Each completed-frame record transfers the filling slot token, length, ingress time, and accumulated MAC status to validation. The source supplies MAC errors with the affected frame by its final beat. The capture enforces the 1,514-byte length limit, drains drops through the end marker, and reports drop reasons using version 1 fault bits. See the [chunk 6 capture contract and verification](chunk6_verification.md).

## Feed validation and admission

The single-clock receive wrapper selects one configured IPv4/UDP source and destination tuple, MoldUDP64 session, initial expected sequence, and stock-locate table. It validates a complete captured frame before reserving descriptors. The private validator reads require the filling slot token and an in-bounds range. CPU reads and validator reads share the synchronous packet bank port, with alternating grants under contention.

All MoldUDP64 blocks in a valid data frame advance sequence, including filtered messages. The supported application message is the 36-byte ITCH Add Order A with side B or S. The descriptor points to the first ITCH byte and carries the configured symbol, capture timestamp, and timestamp from the successful descriptor reservation. A complete group publishes together after validation.

Old duplicates are dropped. Gaps, partial overlaps, malformed configured traffic, checksum failures, and receive overflow latch a fault and disarm. The first fault of an incident advances the epoch. A matching end-of-session message closes the session and disarms. Explicit configuration or resynchronization requires disarm and drained receive work. See the [chunk 7 feed contract and verification](chunk7_verification.md).

## Registers and byte order

The integrated TCM system routes the 4 KiB window at `0x40000000` to the MMIO registers. The JSON lists the exact offsets and access modes. Use aligned 32-bit little-endian accesses. Unsupported offsets, writes to read-only registers, reads from write-only registers, and subword accesses raise a CPU bus fault. A misaligned word access raises the CPU alignment fault before reaching the register block.

- STATUS bits 0-3: current message valid, armed, feed fault, current read fault.
- MESSAGE_TYPE_LOCATE: type in bits 7:0, stock locate in bits 31:16; other bits zero.
- SEQUENCE/TIMESTAMP: low and high words of the stable descriptor's full-width values.
- SYMBOL: eight wire-order symbol bytes, with the first byte in the low byte of SYMBOL_LO. In internal 64-bit symbol fields, byte i occupies bits 8*i +: 8; the serializer emits those bytes in increasing i order.
- QUEUE_OCCUPANCY: RX descriptor occupancy in bits 15:0 (including the current head), TX command occupancy in bits 31:16 (queued commands awaiting serializer acceptance).
- TICKET_SIDE: bit 0 buy=0/sell=1, remaining bits must be zero. Price and quantity are unsigned 32-bit ITCH fixed-point price/shares and must pass configured limits.
- `CONTROL=0` disarms. `CONTROL=1` arms a configured, open feed with no sticky fault. `RESYNC=1` applies the staged tuple, expected sequence, and stock-locate table after disarm, when receive work and the descriptor queue have drained and any launched TX frame has completed. It clears feed fault and ticket staging, advances epoch, and leaves the feed disarmed. Other values and commands in an invalid state raise a bus fault.
- With no current context, read-only descriptor fields return zero. SEND_REASON describes the last completed attempt; reset value is zero, not evidence that an enqueue occurred.
- Telemetry counters are unsigned 64-bit saturating values. Reset clears them. Reading `RX_FRAMES_LO` snapshots all counters at request acceptance and returns its new low half. All other counter reads use the held snapshot, which is initially zero. `RESYNC` preserves the counters and high-water marks.
- Telemetry high-water counters record maximum occupancy since reset. Filtered messages, malformed frames, overflow, sequence faults, and SEND rejection remain distinct counters.

The single-clock control port accepts staged feed settings and per-symbol ticket limits while disarmed. Firmware applies them through `RESYNC`. The integrated send queue supplies TX occupancy, the last SEND reason, successes, rejections, and TX queue high-water. The serializer increments `TX_PACKETS` on each accepted final beat. Board control-plane transport and system address mapping follow in board integration. See the [chunk 10 verification record](chunk10_verification.md).

## Ticket wire encoding

Resolve the PDF's four-byte magic field as ASCII **NTSD**, bytes `4e 54 53 44`, numeric big-endian value `0x4E545344`. `NettSend` remains the project name, not eight bytes squeezed into a four-byte field. Keep version=1 and the 56-byte payload/remaining offsets unchanged. This chunk 0 decision is authoritative for the future serializer and software receiver.

Every multibyte integer in the ticket is big-endian. Flags bit 0 is buy=0/sell=1 and remaining bits are zero; the reserved word is zero. Emit eight space-padded ASCII symbol bytes. Full 64-bit sequence, ticket ID, and ingress timestamp are preserved. Timestamp tick duration is run metadata, not an assumed nanosecond value. See generated TICKET_*_OFFSET/SIZE constants for every field.

## Transmit stream

The MAC-facing stream carries 98 bytes per ticket frame. Lane zero contains the earliest byte. The sink advertises `m_ready` before SOP. The first accepted beat consumes the queue entry and samples the launch timestamp. The serializer then holds each beat through backpressure and completes the frame even if eligibility changes. Reset cancels the partial frame and requires coordinated sink reset.

The lab build uses static source and destination MAC addresses, IPv4 addresses, and UDP ports. It emits untagged Ethernet II with a 20-byte IPv4 header and a checksummed UDP datagram. Board integration supplies address provisioning and the MAC shim for preamble, FCS, and interframe gap. See the [chunk 10 verification record](chunk10_verification.md).

## Board and MAC discovery

No concrete board or MAC configuration was found in the checked-in NettSend source/documents. These remain open deployment inputs; they do not block the generic single-clock contract.

| Input | Status |
| --- | --- |
| Exact Versal board/device | Unknown |
| MAC/MRMAC IP version, port mode, segmentation, metadata | Unknown |
| Stream width, clocks, supported receive backpressure | Unknown; keep adapters parameterized |
| FEC, transceiver setup, MAC reset sequence | Unknown |
| NoC endpoint support and control-plane system address | Unknown |
| Target implemented frequency and numeric latency objective | Unset pending characterization |

## Verification boundary

`make test-contract` checks generated-file freshness, malformed schema rejection, strict C compilation, SystemVerilog elaboration/assertions, type widths, wire constants, and preservation of full-width identities. `make test-build` checks missing tools/cache paths and simulator/comparator failure propagation using isolated temporary fixtures. Existing RTL suites verify legacy behavior. These checks do not implement or prove the future handshake state machines, version 1 decode, MMIO, or packet/ticket datapaths; their behavioral tests belong to the later chunks.
