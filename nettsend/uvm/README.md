# UVM verification environment

This directory starts a UVM environment for the **implemented, in-order
`cpu_pipeline`**, not the future version-1 packet engine.  The latter has a
specified ready/valid protocol but does not yet exist in RTL; pretending to
drive it would create an unverifiable environment.

## Work split

1. **Observation foundation (implemented):** a DUT interface, retirement
   transaction, passive retirement monitor, and order/effect scoreboard.
2. **Memory agents (implemented):** instruction and data responders with
   constrained delay, error injection, reset cancellation, and byte-addressed
   reference memory.
3. **Reference model (implemented offline):** export retirement and CSR timing
   from UVM, then compare them and the final fault against `tools/rv32i_iss.py`.
4. **Stimulus and coverage:** legal/illegal RV32I programs, stalls, redirects,
   reset interruption, CSR rollover, and covergroups/crosses.
5. **Version-1 migration:** add packet read/release/send agents only when the
   documented valid/ready interfaces are wired into the CPU.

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
The packet fixture may still drive the legacy packet-window inputs. A simulator
with UVM is required; the repository's current Verilator targets do not bundle
it, so no Makefile target is added yet. This keeps the established regression
unchanged.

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

The comparison checks instruction identity, register writes, completed memory
accesses and data, packet POPs, and halt/fault metadata. Register effects are
checked through the retirement interface; it does not independently read all
physical registers or compare untouched memory. It also does not yet compare
`next_pc`, packet-read events, or final backing-memory contents. Logging covers
one reset epoch: a reset after a retirement or CSR sample reports a UVM error
and the comparison rejects the run. A UVM simulator and a top/test that maps
all interface signals are still required to exercise the logger against RTL.
