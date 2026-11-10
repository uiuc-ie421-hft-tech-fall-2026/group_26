# Minimal CPU UVM harness

Run from `spot/sim/uvm` with a simulator that supports SystemVerilog UVM.
The simulator must compile/provide `uvm_pkg` and make `uvm_macros.svh` available.

Example with VCS and its bundled UVM:

```sh
vcs -full64 -sverilog -ntb_opts uvm-1.2 -timescale=1ns/1ps -f files.f -top tb_top -o simv
./simv +UVM_TESTNAME=cpu_smoke_test
```

The separate `spot/sim/tb_top.sv` is not part of this file list.

## Contents

- `interfaces/cpu_if.sv`: existing pipeline ports and synthetic packet storage.
- `agents/`: packet item, sequencer/driver, and data-store monitor.
- `env/`: agent wiring and a minimal price-store scoreboard.
- `sequences/`: one synthetic 36-byte ITCH A message.
- `tests/`: one smoke test with phase objections.
- `tb_top.sv`: clock/reset, DUT, tiny instruction ROM, synchronous memory responses, watchdog.

The driver holds the message and its bytes until POP, with a bounded wait.
The ROM polls VALID, reads the big-endian price at message offset 32, stores
10000 at data address zero, then releases the message. The checker requires
exactly one full-word store with that value. A missing POP times out.

## Architecture scope

Based on `spot/docs/Architecture_Master.pdf`, sections 4, 5, 9, and 10.
This is only a smoke framework. It instantiates `cpu_pipeline` because the current
`cpu` wrapper leaves the pipeline ports unconnected and imports a different
type package.

The current RTL still has the legacy combinational packet port. Feeding one
synthetic message at offset zero lets the smoke program use message-relative
offsets; this does not implement the version 1 packet interface. The harness
does not validate Ethernet/MoldUDP64 framing or implement a full CPU oracle.

Next integration points from the architecture:
- Replace the legacy packet model with req/rsp and completion-qualified release.
- Add ELF-loaded instruction/data TCM and a retirement reference monitor.
- Extend the checker for bounds/faults, stalls, reset, and message ownership.
- Add SEND, command-queue, epoch, and ticket checking when those RTL ports exist.
