# Chunk 9 SEND admission and TX command queue

Verified December 3, 2026 against `35b01fe` with the chunk 9 changes applied. The integrated TCM CPU executes `NET.SEND` against the transmit command queue. The serializer is the next chunk.

## Acceptance and launch

- The CPU drains MEM and WB before capturing the context generation and staged side, price, and quantity. It holds one request and then waits for its tagged response. It writes one or zero to the destination register and prevents younger operations from overtaking the attempt. A malformed instruction or older CPU fault prevents issue. A response with a mismatched generation causes a visible internal CPU fault.
- The eight-entry queue evaluates one attempt at acceptance. Rejections are ordered by disarmed or feed fault, bad context, limits, duplicate, then full. Bad context includes an empty descriptor, a stale generation or epoch, and a sticky packet read fault. The active symbol configuration supplies the positive price and quantity bounds. A full queue returns `SEND_FULL`. Space created by a launch on the same edge is available for enqueue.
- Each success takes a snapshot of staging and the trusted descriptor's sequence, epoch, symbol, and ingress timestamp. The queue assigns a monotonic ticket ID starting at one. Rejections leave the ID and duplicate guard unchanged. The guard remembers the highest successfully enqueued sequence in each active epoch because the RX queue presents strictly increasing sequences. Software can retry the current descriptor after a rejection.
- The maximum 64-bit ticket ID is reserved to prevent rollover. An otherwise eligible attempt at that boundary rejects as disarmed, invalidates waiting commands, and latches the generation-exhausted feed fault. A coordinated reset clears this fault and restarts ticket numbering.
- `tx_valid` exposes the eligible oldest command. The consumer raises `tx_ready` on launch and consumes the command once. A descriptor POP or later staging write leaves a queued command unchanged. Disarm, end-of-session, a receive integrity fault, or an epoch change drops waiting commands before launch. A successful SEND reports queue acceptance even if a later fault discards that command.
- MMIO exposes the last SEND reason and current TX occupancy. The telemetry snapshot includes saturating SEND successes and rejections and the TX queue high-water mark. These counters survive `RESYNC`. `TX_PACKETS` is reserved for the serializer's completed packets.

## Checks

```sh
make test-tx
make test-rx-system
make -j 3 test check riscv
```

- The queue scoreboard compared 1,716 attempts and 975 launched commands across the default eight-entry queue, a three-entry queue, and four seeds. Directed cases exercised rejection priority, simultaneous dequeue and enqueue while full, retry, held responses, staging changes, disarm, epoch invalidation, and reset with an outstanding result. A near-limit queue test and the receive regression checked ticket ID exhaustion and propagation into the feed fault.
- The CPU suite matched 32 RTL and instruction-set reference cases and 40 delayed SEND attempts. It checked both request and response stalls, result forwarding, wrong-path SEND, illegal operands, an older bus fault, mismatched response tags, and reset during a request or response.
- Both full firmware images passed 30 raw Ethernet replay runs across five scenarios and three seeds. The tests checked command metadata at launch, per-symbol limits, the blocked eight-entry queue and its two full rejections, and suppression of launches on gap and end-of-session invalidation. A separate real-frame CPU test checked duplicate rejection, sticky read-fault rejection, explicit disarm, and the resulting counters. The MMIO suite passed 108 register, command, and snapshot checks.

Local evidence is in `sim/obj_tx/regression.log`, `sim/obj_tx/core/`, and `sim/obj_rx_system/`. Verification ends at command launch. Ethernet serialization, packet checksum generation, and board timing remain later gates.
