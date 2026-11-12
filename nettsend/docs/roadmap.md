# Where we go from here

See [CHANGELOG.md](CHANGELOG.md) for landed changes. The active implementation plan is [ethanrtl.md](ethanrtl.md). The implemented core contract is [core_contract.md](core_contract.md); the frozen v1 network interface is [rtl_interface_v1.md](rtl_interface_v1.md). [architecture.md](architecture.md) covers maps, mailbox, fixtures, and how to run.

## Where we are

Done:

- Chunk 0: baseline + generated v1 contract (`nettsend_v1`). See [chunk0_verification.md](chunk0_verification.md).
- Chunk 1: retirement, counters, faults, `core_checker`. See [chunk1_verification.md](chunk1_verification.md).
- Three-layer scoreboard on the **cache** hierarchy (`make bench` → [latency_results.md](latency_results.md)).
- Software half of chunk 2: TCM linker map, runtime `.rx_frames`, host oracle, sparse `elf2hex --split`.

Next (Ethan):

- Chunk 2 RTL: synchronous I/D TCM + system wrapper + `test-elf` loading `tick_tcm.hex`.
- Chunks 3–4: synchronous PKT reads and release; two-path comparison.

## Non-goals for now

- Versal bitstream / AXI MAC / real DRAM controller (chunk 12).
- TCP or exchange order entry.
- Linux on the RV32I core (Linux stays on ARM PS later).
- Replacing the trading core with the OoO frontend / ROB / LSQ.

## Roles

- **Ethan:** all version-1 RTL (TCM, packet unit, receive/TX). Owns [ethanrtl.md](ethanrtl.md).
- **Daniel:** UVM environment for the implemented pipeline (`nettsend/uvm/`).
- **Constantine:** fixture sequences and offset checks against `build_frame.py`.
- **Sreeram:** software / linker / loader / scoreboard / docs; later ARM-side Linux and board bring-up.
