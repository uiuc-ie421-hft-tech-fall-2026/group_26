`include "uvm_macros.svh"

module tb_top;
    timeunit 1ns;
    timeprecision 1ps;

    import uvm_pkg::*;
    import cpu_uvm_pkg::*;

    bit clk = 0;
    always #5ns clk = ~clk;
    cpu_if bus(clk);

    // The outer cpu wrapper has unconnected pipeline ports; test the core directly.
    cpu_pipeline dut (
        .clk(clk), .rst(bus.rst),
        .imem_addr(bus.imem_addr), .imem_rmask(bus.imem_rmask),
        .imem_rdata(bus.imem_rdata), .imem_resp(bus.imem_resp),
        .dmem_addr(bus.dmem_addr), .dmem_rmask(bus.dmem_rmask),
        .dmem_wmask(bus.dmem_wmask), .dmem_rdata(bus.dmem_rdata),
        .dmem_wdata(bus.dmem_wdata), .dmem_resp(bus.dmem_resp),
        .pkt_valid(bus.pkt_valid), .pkt_len(bus.pkt_len),
        .pkt_pop(bus.pkt_pop), .pkt_addr(bus.pkt_addr), .pkt_rdata(bus.pkt_rdata)
    );

    function automatic logic [31:0] instr_at(input logic [31:0] addr);
        case (addr)
            32'haaaaa000: return 32'h0000360b; // PKT.VALID x12
            32'haaaaa004: return 32'hfe060ee3; // beq x12, x0, -4
            32'haaaaa008: return 32'h02000593; // addi x11, x0, 32
            32'haaaaa00c: return 32'h0005a50b; // PKT.LW x10, 0(x11)
            32'haaaaa010: return 32'h00a02023; // sw x10, 0(x0)
            32'haaaaa014: return 32'h0000500b; // PKT.POP
            32'haaaaa018: return 32'h0000006f; // jal x0, 0
            default: return 32'h00000013;      // nop
        endcase
    endfunction

    // Small synchronous responders only; replace with ELF-loaded TCM models later.
    always @(posedge clk) begin
        if (bus.rst) begin
            bus.imem_resp <= 0;
            bus.imem_rdata <= 0;
            bus.dmem_resp <= 0;
        end else begin
            bus.imem_resp <= |bus.imem_rmask;
            bus.imem_rdata <= instr_at(bus.imem_addr);
            bus.dmem_resp <= (|bus.dmem_rmask) || (|bus.dmem_wmask);
        end
    end
    assign bus.dmem_rdata = 32'h0;

    initial begin
        bus.rst = 1;
        repeat (4) @(negedge clk);
        bus.rst = 0;
    end

    initial begin
        uvm_config_db#(virtual cpu_if)::set(null, "uvm_test_top.env.agent.*", "vif", bus);
        run_test();
    end

    initial begin
        #20us;
        `uvm_fatal("WATCHDOG", "UVM smoke test timed out")
    end
endmodule
