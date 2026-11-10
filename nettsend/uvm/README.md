# UVM verification environment

This directory starts a UVM environment for the **implemented, in-order
`cpu_pipeline`**, not the future version-1 packet engine.  The latter has a
specified ready/valid protocol but does not yet exist in RTL; pretending to
drive it would create an unverifiable environment.

## Work split

1. **Observation foundation (implemented):** a DUT interface, retirement
   transaction, passive retirement monitor, and order/effect scoreboard.
2. **Memory agents:** instruction and data responders with constrained delay,
   error injection, reset cancellation, and a byte-addressed reference memory.
3. **Reference model:** connect the existing `tools/rv32i_iss.py` behavior (or
   a SystemVerilog predictor) to the scoreboard for retire/register/memory/fault
   comparison.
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

The environment is passive in this slice: existing `mem_delay`/packet fixtures
may continue to drive response-side signals. It needs a simulator with UVM;
the repository's current Verilator targets do not bundle UVM, so no Makefile
target is added yet. This keeps the established regression unchanged.
