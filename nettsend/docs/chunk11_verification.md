# Chunk 11 G3 replay and measurements

Verified December 3, 2026 against `92f92fc` with the chunk 11 changes applied. The complete regression passed and the replay sweep checked 162 trials, 31,104 offered data frames, 35,100 published messages, and 25,212 emitted packets.

## Replay and lossless operating points

Both firmware builds run the same C strategy with the same generated Ethernet bytes, TCM timing, and MAC-stream model. The 192-frame corpus per seed contains two selected stock locates, unselected locates, Add Orders of both sides, unsupported but framed messages, and multi-message and all-filtered frames. The three seeds vary prices and quantities. Each receive beat contains up to 16 bytes, and the TX sink offers one ready cycle in eight. Paired input offers two frames 32 cycles apart. The source follows absolute SOP offsets even after a feed fault.

| Arrival pattern | Access | Fastest lossless tested period, cycles/frame | Relevant messages per million cycles | Next faster tested period with losses |
| --- | --- | ---: | ---: | ---: |
| Steady | Ordinary loads | 500 | 3,666.7 | 480 |
| Steady | Custom packet reads | 400 | 4,583.3 | 380 |
| Paired | Ordinary loads | 520 | 3,525.6 | 480 |
| Paired | Custom packet reads | 400 | 4,583.3 | 360 |

Each lossless point passed all three seeds with every data frame accepted and every eligible ticket launched. The first failed points hit capture overflow and disarmed. The sweep counts ingress overflows separately from frames that were captured and then discarded after disarm. Ticket goodput counts launches during the fixed offered window. Packet totals include frames that finish during drain. These bounds apply to the 192-frame trials and the stated pacing model.

## Time and instruction boundaries

| Event | Sample |
| --- | --- |
| t0 | Accepted RX start beat |
| t1 | Atomic publication of the descriptor group |
| t2 | First rising edge where the descriptor is observable as the CPU's current context |
| Handler start | Retirement of the message-length read |
| t3 | Retirement of the firmware's single staging-quantity decision store, including a zero proposal |
| t4 | Successful SEND enqueue |
| t5 | Accepted TX start beat |

The testbench observes existing transactions and retirements. The firmware adds no timing reads to the per-message path. The handler instruction count runs from the length-read retirement through the decision store, inclusive. Stage timestamps in the CSV are relative to the first offered data frame. The raw logs retain the full external timestamps. Receive-to-egress latency is t5 minus t0, measured at the two simulated stream interfaces.

At the matched steady point of 1,200 cycles/frame, the three seeds yielded 1,056 handled messages and 768 launched tickets per mode. The table reports p50 / p99. Percentiles use the nearest rank across pooled observations.

| Metric | Ordinary loads | Custom packet reads |
| --- | ---: | ---: |
| Validation, t0 to t1 | 148 / 244 cycles | 148 / 244 cycles |
| Queue wait, t1 to t2 | 268 / 568 cycles | 211 / 447 cycles |
| Dispatch, t2 to handler start | 37 / 40 cycles | 30 / 34 cycles |
| Handler, start to t3 | 224 / 224 cycles | 170 / 170 cycles |
| Handler retirements | 68 / 68 instructions | 55 / 55 instructions |
| Strategy to enqueue, t3 to t4 | 2 / 2 cycles | 2 / 2 cycles |
| Enqueue to egress, t4 to t5 | 12 / 16 cycles | 12 / 16 cycles |
| Receive to egress, t0 to t5 | 474 / 1,090 cycles | 413 / 901 cycles |

## Reproduction and evidence

```sh
make test-e2e
make bench-replay
make -j 3 test check riscv
```

`test-e2e` includes 36 complete firmware replays, the coordinated reset of a partially transmitted frame, and four open-loop smoke trials. The full targets check wire payloads and checksums, symbol filtering, fault and recovery behavior, SEND admission and retirement, ownership, and cache and CPU regressions.

`sim/obj_replay/sweep/report.md` records the full rate matrix and tool versions. `trials.csv` holds the per-seed corpus hashes, queue peaks, drops, faults, SEND results, and launch counts. `messages.csv` contains the time points for each handled descriptor, and `distributions.csv` records the sample count, minimum, p50, p99, and maximum per stage. Runtime Ethernet inputs, emitted packet bytes, and raw event logs sit under each trial directory. The combined run is recorded in `sim/obj_replay/regression.log`.
