# Where we go from here

[architecture.md](architecture.md) is the contract for the packet-window ISA and the shared fixture. How to build and run the tree is in [How to run](architecture.md#how-to-run). This note is the order of work from the host framework that is already in the tree.

## Where we are

The tree can already:

- Parse one synthetic ITCH Add Order on the host (`sw/tick.c`) and print nanoseconds per message.
- Assemble that same program as an RV32I ELF with ordinary loads (`sw/tick.elf`) and with `PKT.*` (`sw/tick_pkt.elf`). The ELF reset address is `0xaaaaa000`.
- Run a six-instruction Verilator smoke test (`sim/tb_top.sv`) that checks `PKT.LW` of the price field.

That smoke test is not the C workload. The AXI-Stream feeder holds one frame. There is no retired-instruction count, no minimum / p99 / maximum, no Linux number, and no Versal flow. `OOO_core/` stays the throughput reference. It is not the trading core.

The comparison that answers the proposal is three layers on the same messages:

1. Host software, already printing nanoseconds per message.
2. This in-order core, using ordinary loads from a packet image in memory.
3. The same program with `PKT.*`, so the only change is that header fields come from the packet window instead of data memory.

## Next, in order

Each step fits the current repo. None of them needs a board.

1. Load `sw/tick.elf` into the Verilator memory at `0xaaaaa000` and run it to completion. That is layer 2. Record `rdcycle` around parse plus book update, and the number of retired instructions in that region.
2. Run `sw/tick_pkt.elf` on the same fixture. That is layer 3. The only intended difference is `PKT.*` instead of loads from the packet image. Publish the cycle and instruction delta next to the host’s nanoseconds-per-message line.
3. Teach the feeder to accept a short sequence of frames and check `PKT.POP` between them. Report minimum, p99, and maximum cycles per message, not a single smoke-test pass.
4. Grow the fixture past one Add Order: a cancel and a second add, still Ethernet / IPv4 / UDP with fixed offsets. Keep `tests/fixtures/build_frame.py` as the source of truth so the C parser and the stream stay aligned.

## After those numbers exist

Leave TCP, a Linux boot, and the Versal NoC until the three layers above have cycle and instruction counts. Linux does not go on this RV32I core. When a board and the AMD tools show up:

- The control plane is the ARM processing system.
- This pipeline stays in programmable logic.
- Market-data beats stay off the DRAM path the OS uses.
- Area and timing are collected on that bitstream.

The tick path remains Ethernet, IPv4, and UDP. TCP is order entry or the control plane.

## Roles

- Daniel: ELF load and a clean cycle / instruction count on the existing pipeline, without rewriting forwarding.
- Ethan: multi-frame AXI-Stream window and, later, the MAC side of the same `pkt_*` ports.
- Constantine: the longer trace and the offset checks against `build_frame.py`.
- Sreeram: the comparison of host nanoseconds, bare-metal loads, `PKT.*`, and later Linux on the ARM side, plus board bring-up when hardware exists.
