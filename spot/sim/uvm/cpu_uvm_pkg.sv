package cpu_uvm_pkg;
    timeunit 1ns;
    timeprecision 1ps;

    import uvm_pkg::*;
    `include "uvm_macros.svh"

    `include "agents/cpu_packet.svh"
    `include "agents/cpu_driver.svh"
    `include "agents/cpu_monitor.svh"
    `include "agents/cpu_agent.svh"
    `include "env/cpu_scoreboard.svh"
    `include "env/cpu_env.svh"
    `include "sequences/cpu_smoke_sequence.svh"
    `include "tests/cpu_smoke_test.svh"
endpackage
