# Where we go from here

See [CHANGELOG.md](CHANGELOG.md) for landed changes. [architecture.md](architecture.md) is the contract. How to build and run is under [How to run](architecture.md#how-to-run).

## Where we are

Done:

- Host parse of the shared fixture (`sw/tick_host`) with ns per message.
- In-order five-stage pipeline with valid bits, MEM-owned dmem, and `PKT.*`.
- OoO I-cache / D-cache / arbiter / burst adapter behind thin adapters (`memory_subsystem`). Packet window bypasses caches. ISS-backed `make test-*` suites.
- Tree lives under `nettsend/` (formerly `spot/`).
- Read-only `rdcycle` / `rdinstret` CSR subset.
- Multi-message A/D fixture from `build_frame.py` (`frames.bin` + `frame_data.h`).
- The cached benchmark runs the sequence with a mailbox in `sim/obj_bench/load.elf` and `sim/obj_bench/custom.elf`.
- `make bench` uses the multi-frame feeder and generates the three-layer report at `sim/obj_bench/latency_results.md`. See the [historical results](latency_results.md).
- The version 1 TCM core runs against synchronous packet slots and a descriptor queue. The [RTL implementation plan](ethanrtl.md) tracks the receive capture and parser work.

## Non-goals for now

- Versal bitstream / AXI MAC / real DRAM controller.
- TCP or order-entry path.
- Linux on the RV32I core (Linux stays on ARM PS later).
- Cache features: `ufp_interrupt`, multiple outstanding dmem ops, traps, full CSR file.
- Replacing the trading core with the OoO frontend / ROB / LSQ.

## After the numbers exist

When a board and AMD tools show up:

- Control plane: ARM processing system.
- Data plane: this pipeline in programmable logic.
- Market-data beats stay off the DRAM path the OS uses.
- Collect area and timing on that bitstream.

## Roles

- Daniel: pipeline / CSR / ELF bring-up; rebase before editing `cpu_pipeline.sv` or `cpu.sv`.
- Ethan: multi-frame AXI-Stream window (`pkt_axis_feeder` `DEPTH`); later MAC side of `pkt_*`.
- Constantine: fixture sequence and offset checks against `build_frame.py`.
- Sreeram: three-layer scoreboard, docs, and later ARM-side Linux / board bring-up.
