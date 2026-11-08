module cpu
import rv32i_types::*;
(
    input   logic        clk,
    input   logic        rst,

    output  logic [31:0] dram_addr,
    output  logic        dram_read,
    output  logic        dram_write,
    output  logic [63:0] dram_wdata,
    input   logic        dram_ready,

    input   logic [31:0] dram_raddr,
    input   logic [63:0] dram_rdata,
    input   logic        dram_rvalid,

    // Packet window (bypasses caches)
    input   logic        pkt_valid,
    input   logic [15:0] pkt_len,
    output  logic        pkt_pop,
    output  logic [15:0] pkt_addr,
    input   logic [31:0] pkt_rdata,
    output  logic halted,
    output  logic [2:0] fault_code,
    output  logic [31:0] fault_pc, fault_inst, fault_value,
    output  logic [63:0] cycle_count, instret_count,
    output  core_trace_t trace,
    output  core_events_t events
);
    logic [31:0] imem_addr;
    logic [3:0]  imem_rmask;
    logic [31:0] imem_rdata;
    logic        imem_resp;

    logic [31:0] dmem_addr;
    logic [3:0]  dmem_rmask;
    logic [3:0]  dmem_wmask;
    logic [31:0] dmem_rdata;
    logic [31:0] dmem_wdata;
    logic        dmem_resp;

    cpu_pipeline cpu_pipeline_i (
        .clk(clk),
        .rst(rst),
        .imem_addr(imem_addr),
        .imem_rmask(imem_rmask),
        .imem_rdata(imem_rdata),
        .imem_resp(imem_resp),
        .imem_error(1'b0),
        .dmem_addr(dmem_addr),
        .dmem_rmask(dmem_rmask),
        .dmem_wmask(dmem_wmask),
        .dmem_rdata(dmem_rdata),
        .dmem_wdata(dmem_wdata),
        .dmem_resp(dmem_resp),
        .dmem_error(1'b0),
        .pkt_valid(pkt_valid),
        .pkt_len(pkt_len),
        .pkt_pop(pkt_pop),
        .pkt_addr(pkt_addr),
        .pkt_rdata(pkt_rdata),
        .halted(halted), .fault_code(fault_code),
        .fault_pc(fault_pc), .fault_inst(fault_inst), .fault_value(fault_value),
        .cycle_count(cycle_count), .instret_count(instret_count), .trace(trace), .events(events)
    );

    memory_subsystem memory_subsystem_i (
        .clk(clk),
        .rst(rst),
        .imem_addr(imem_addr),
        .imem_rmask(imem_rmask),
        .imem_rdata(imem_rdata),
        .imem_resp(imem_resp),
        .dmem_addr(dmem_addr),
        .dmem_rmask(dmem_rmask),
        .dmem_wmask(dmem_wmask),
        .dmem_wdata(dmem_wdata),
        .dmem_rdata(dmem_rdata),
        .dmem_resp(dmem_resp),
        .dram_addr(dram_addr),
        .dram_read(dram_read),
        .dram_write(dram_write),
        .dram_wdata(dram_wdata),
        .dram_ready(dram_ready),
        .dram_raddr(dram_raddr),
        .dram_rdata(dram_rdata),
        .dram_rvalid(dram_rvalid)
    );
endmodule : cpu
