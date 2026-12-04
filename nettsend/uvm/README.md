# UVM verification environment

This directory contains a UVM environment for the implemented, in-order
`cpu_pipeline`. It covers RV32I and the implemented legacy packet-window ISA
extension. The separate version-1 ready/valid packet engine is not wired into
this RTL.

The environment has instruction and data memory responders, a packet agent
with sequencer/driver/monitor, a retirement monitor, an in-order scoreboard,
an effect scoreboard, functional coverage, a UVM ISS logger, and the RTL
contract checker. Three UVM program sequences exercise RV32I, packet ISA, and
both instruction sets interleaved.

## Work split

1. **Observation foundation (implemented):** a DUT interface, retirement
   transaction, passive retirement monitor, and order/effect scoreboard.
2. **Memory agents (implemented):** instruction and data responders with
   constrained delay, error injection, reset cancellation, and byte-addressed
   reference memory.
3. **Reference model (implemented offline):** export retirement and CSR timing
   from UVM, then compare them and the final fault against `tools/rv32i_iss.py`.
4. **Stimulus and coverage (implemented):**
   legal/illegal RV32I programs, stalls, redirects, reset interruption, CSR
   rollover, and covergroups/crosses.
5. **Version-1 migration (preparation):** a standalone passive protocol
   checker and its directed self-test are available. Add packet
   read/release/send agents and connect them when the documented valid/ready
   interfaces are wired into the CPU.

## Verilator setup and smoke test

From `nettsend/`, install Verilator 5.054 and the compatible UVM 2020-3.2
library within this directory, then compile and run the pipeline UVM top:

```sh
./tools/setup_verilator.sh
make lint-core check-uvm test-uvm-smoke
```

The setup script uses `.tools/` for both source checkouts and the Verilator
installation; the Makefile selects that Verilator automatically. The first
setup needs GitHub access and C++ build tools. The smoke target builds
`sim/obj_uvm_verilator/Vns_cpu_tb`, runs the `dependencies` program with seed 1
and a small packet ISA program with seed 3, checks UVM error and fatal counts,
and compares both retirement traces with the ISS. Results are under
`sim/obj_uvm_cases/`.

This build uses `UVM_NO_DPI`, which avoids a separate UVM DPI build but limits
UVM regular-expression and backdoor features. The current pipeline smoke test
does not use those features. Verilator is a two-state simulator, so these tests
do not verify X/Z behavior. The smoke and full-suite runners both use Verilator.

## Part 1 integration

Compile `uvm/ns_cpu_if.sv` before `uvm/ns_cpu_uvm_pkg.sv` and your UVM top. In
the top, instantiate `ns_cpu_if vif(clk)`, wire its raw signals to
`cpu_pipeline`, and map the packed RTL observability records field-for-field:

```systemverilog
assign vif.trace_valid = trace.valid;
assign vif.trace_order = trace.order;
// ...map every remaining trace/events field in the same manner...
uvm_config_db#(virtual ns_cpu_if)::set(null, "uvm_test_top.env*", "vif", vif);
```

Part 1's retirement monitor is passive. With Part 2 enabled, the memory agents
own the instruction/data response signals; do not also connect `mem_delay`.
The packet fixture may still drive the legacy packet-window inputs. The
Verilator targets compile the locally installed UVM library from source.

## Part 2: memory responders

`ns_cpu_env` now constructs active `imem_agent` and `dmem_agent`. Do not also
connect `mem_delay` to the same response signals. Configure each agent before
`run_test`; both use the `cfg` configuration key relative to their instance.

```systemverilog
ns_memory_cfg imem_cfg = ns_memory_cfg::type_id::create("imem_cfg");
ns_memory_cfg dmem_cfg = ns_memory_cfg::type_id::create("dmem_cfg");
imem_cfg.min_latency = 0; imem_cfg.max_latency = 6;
dmem_cfg.min_latency = 0; dmem_cfg.max_latency = 13;
uvm_config_db#(ns_memory_cfg)::set(null, "uvm_test_top.env.imem_agent", "cfg", imem_cfg);
uvm_config_db#(ns_memory_cfg)::set(null, "uvm_test_top.env.dmem_agent", "cfg", dmem_cfg);
```

Preload a program or data from a test using `env.imem_agent.write_word()` and
`env.dmem_agent.write_word()`. Agents return little-endian aligned words,
honor byte write strobes, emit exactly one response for a captured request, and
never modify a store when `inject_error` selects its address. Reset discards a
pending request and suppresses any response, while preserving memory contents.

## Part 3: reference comparison

`ns_cpu_env.iss_logger` writes `uvm_trace.csv`, `uvm_csr.csv`, and
`uvm_status.csv` at the end of a run. Stop the UVM test after the first retired
`jal x0,0` (the existing harness terminator), or after `halted` is asserted
for a fault. Then run:

```sh
python3 tools/compare_uvm_iss.py --mem program.hex
python3 -m unittest discover -s tests -p 'test_uvm_iss.py' -v
```

Provide the same initial program and data to both the agents and the ISS.
`--data data.hex` loads data images with `@` byte addresses (repeatable),
`--pkt frame.bin` supplies packet frames in order, and `--imem-fault` /
`--dmem-fault` specify exact injected addresses (repeatable; data addresses
are aligned bus addresses). See `--help` for output paths, initial INSTRET,
and other options. The ISS uses one shared address space, so the images must
not require different instruction and data bytes at the same address.

The logger paths can be overridden via the `trace_path`, `csr_path`, and
`status_path` config-db keys at `uvm_test_top.env.iss_logger`. If the DUT uses
nonzero counter reset parameters, set its `cycle_reset_value` and
`instret_reset_value` config-db values using `logic [63:0]`, and pass the same
INSTRET value with `--initial-instret`. CSR timing is counted from clock edges
and retirements, rather than copied from DUT counters.

The comparison checks instruction identity, next PC, register writes, completed
memory accesses and data, packet POPs, and halt/fault metadata. The UVM trace
CSV now includes `next_pc` after `pc`; traces from before that addition must be
regenerated. Register effects are
checked through the retirement interface; it does not independently read all
physical registers or compare untouched memory. The ISS comparison does not yet
compare packet-read events or final backing-memory contents. Logging covers
one reset epoch by default: a reset after a retirement or CSR sample reports a
UVM error. The supplied reset tests explicitly enable `restart_on_reset` to
discard the interrupted epoch and compare the restarted one.

## Part 4: stimulus and coverage

`ns_cpu_tb.sv` wires the pipeline to the UVM environment. `ns_cpu_test` loads a
word-per-line hex program, varies memory latency by seed, can inject one exact
instruction or data bus error, and stops at a fault or retired `jal x0,0`.
It bounds each run with a timeout. The packet window starts empty in the
image-based tests. A test can preload one raw frame with `+PKT=frame.bin`. A sequence can send `ns_packet_item`
objects through `env.packet_agent.sequencer`. The packet driver also exposes
`load_frame(item)` for setup before reset release. Each item has constrained
random bytes and a length of 1 to 2048 bytes. The fixture stores up to 16
frames and resets the current frame index on CPU reset. Packet reads beyond a
frame's length return zero.

The effect scoreboard compares data-bus completions with retirement records,
correlates packet read/POP events by order, and checks all six implemented
packet operations (byte, halfword, word, valid, length, POP) against the frame
fixture. The offline ISS comparison checks the full instruction stream. Packet
operation and offset bins are sampled from retired instructions.

## UVM instruction sequences

The virtual sequencer connects program sequences to instruction/data memory and
the packet agent. `ns_rv32_sequence` covers legal RV32I arithmetic, loads,
stores, branches in both directions, jumps, FENCE, and counter CSR reads with
constrained random operands. `ns_packet_isa_sequence` covers all six packet
operations across two randomized frames, including reads at frame boundaries
and an empty window. `ns_mixed_isa_sequence` alternates packet and RV32I
instructions and uses packet results in arithmetic, memory, and control flow.
Each sequence writes `sequence_program.hex`; packet sequences also write
`sequence_packet_0.bin` and `sequence_packet_1.bin` for the ISS comparison.

```sh
make test-uvm-sequences
# or select seeds:
python3 tools/run_uvm_sequences.py --seeds 1 7 23
```

The runner checks UVM errors, verifies that the requested instruction families
actually retired, compares each run with the ISS, and stores `coverage.dat`.
`make test-uvm-suite` runs the existing program suite and these sequence tests.

The top also instantiates `sim/core_checker.sv`, which independently counts
cycles and retirements and correlates memory and packet completion events with
their retirement identities. It checks for outstanding effect records at a
fault halt. Its CSR timing output is `uvm_checker_csr.csv`; the ISS comparison
continues to use the UVM logger's separate `uvm_csr.csv`.

Generate the directed and randomized programs without a simulator:

```sh
python3 tools/run_uvm_suite.py
python3 -m unittest discover -s tests -p 'test_uvm*.py' -v
```

To compile and run the full suite with Verilator, use:

```sh
make test-uvm-suite
# or choose seeds:
python3 tools/run_uvm_suite.py --run --seeds 1 7 23
```

The script builds the standard and near-rollover Verilator binaries, then runs
each program and seed in a separate
directory under `sim/obj_uvm`, and runs the ISS comparison after each
simulation. Each directory contains a simulation log, the three ISS inputs,
and `coverage.dat` from Verilator user coverage. The reset-memory case interrupts a load with initially
zero data; restart comparison would need a memory snapshot if a pre-reset
store had completed. The suite includes memory and fetch reset, faults, and a
near-rollover counter configuration.

Coverage is sampled from actual retirement, response, reset, halt, and counter
signals. It includes opcode and memory widths, branch kind crossed with
taken/not-taken, instruction/data wait length, reset with outstanding requests,
fault classes, and low-half counter rollover. Coverage bins describe goals, not
proof of closure; inspect or merge the Verilator `coverage.dat` files as needed.

## Part 5: version-1 protocol preparation

`ns_v1_protocol_checker.sv` is a passive, UVM-independent checker for the
future packet-read, release, and send channels. Connect it to the actual
version-1 ports only once those ports exist. Compile the generated
`rtl/pkg/nettsend_v1_pkg.sv` before the checker. The checker samples on the
rising edge and uses the packed payload types directly. In normal operation it
reports violations through `$error` and exposes a cumulative `error_count`.

It checks held payloads under backpressure, one outstanding read/send,
response ownership and generation, valid widths, zero data for read faults,
send success/reason consistency, and reset cancellation. Requests accepted on
the same edge as consumption of the preceding response are allowed; a response
without an earlier accepted request is rejected, including a same-edge first
request and response. Set `CHECK_GENERATION=0` only for deliberate stale-
generation injection, and separately check the CPU's required visible fault.

The self-test uses synthetic signals and deliberately creates both legal and
illegal exchanges. For example, with Verilator installed:

```sh
PERL5LIB=.tools/perl5 .tools/verilator-install/bin/verilator \
  --binary --timing --assert -Wno-TIMESCALEMOD \
  --top-module tb_v1_protocol_checker -Mdir sim/obj_v1_protocol \
  rtl/pkg/nettsend_v1_pkg.sv uvm/ns_v1_protocol_checker.sv \
  uvm/tests/tb_v1_protocol_checker.sv
sim/obj_v1_protocol/Vtb_v1_protocol_checker
```

This checker and self-test do not establish eventual response
liveness, instruction-to-transaction identity, context ownership, packet data
correctness, send decision priority, enqueue effects, or CPU stale-response
handling. Those checks require the real endpoints and their observation points.

## Packet ownership UVM environment

`ns_ownership_tb.sv` provides a separate UVM top for `packet_ownership` and its
slot allocator, descriptor queue, and packet store. Its active agent submits
seeded legal frame groups, writes randomized payload bytes, reads each published
message at randomized widths and offsets, holds responses under backpressure,
and releases descriptors. The scoreboard checks published descriptor order,
context generation changes, occupancy, and context-valid consistency. Coverage
tracks frame sizes, descriptor counts, queue occupancy, read width/fault, and
response stall length. The SV transaction also declares the legal constraints;
the seeded generator selects from those legal ranges so Verilator does not need
an external SAT solver.

```sh
make build-uvm-ownership-verilator
make test-uvm-ownership
```

The runner uses seeds 1, 7, and 23 by default. Simulation logs and per-seed
Verilator coverage data are written under `sim/obj_uvm_ownership/runs/`.

## RX feed UVM environment

`ns_rx_tb.sv` verifies the integrated `rx_feed` boundary, including stream
capture, Ethernet/IPv4/UDP/MoldUDP64 parsing, descriptor publication, and
ownership release. The stream agent creates seeded frames with selected and
filtered messages, plus unsupported, foreign, and bad-IP-checksum outcomes. The
scoreboard predicts feed counters, sequence/epoch changes, TX permission, and
published descriptor metadata. The monitor checks stream stability if ingress
is backpressured; coverage samples frame outcome, message count, and admitted
message count.

```sh
make build-uvm-rx-verilator
make test-uvm-rx
```

The runner uses seeds 1, 7, and 23 by default. Logs and coverage data are
written under `sim/obj_uvm_rx/runs/`.

## TX queue and serializer UVM environment

`ns_tx_tb.sv` connects `tx_command_queue` directly to `tx_serializer`. The SEND
agent generates bounded legal ticket data plus disarmed, out-of-limit, and
duplicate requests. The output monitor applies seeded backpressure and checks
stream stability, launch ordering, complete Ethernet/IPv4/UDP ticket contents,
and both checksums. Coverage samples SEND outcome, reason, symbol locate, and
side.

```sh
make build-uvm-tx-verilator
make test-uvm-tx
```

The runner uses seeds 1, 7, and 23 by default. Logs and coverage data are
written under `sim/obj_uvm_tx/runs/`.

## Full RX-to-CPU-to-TX UVM environment

`ns_e2e_tb.sv` instantiates the complete `nettsend_rx_system` and runs a small
RV32 firmware image that configures and arms RX, reads packet fields through
the custom packet instructions, stages tickets, sends them with `net.send`,
and exits after the feed session-end marker. The sequence sends two seeded,
valid MoldUDP64 Add Order messages and then closes the session. The scoreboard
checks CPU packet-pop and ticket-enqueue retirements, ticket launch metadata,
serialized frame bytes and checksums, and final RX/TX drain state. TX output
uses seeded backpressure.

```sh
make build-uvm-e2e-verilator
make test-uvm-e2e
```

The runner uses seeds 1, 7, and 23 by default. Firmware images, logs, and
coverage data are written under `sim/obj_uvm_e2e/`.
Reset clears pending protocol obligations but preserves `error_count`. The
testbench is responsible for ending a run after pending operations drain.
