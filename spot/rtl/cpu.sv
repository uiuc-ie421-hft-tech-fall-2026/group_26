module cpu 
import rv32im_types::*;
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
    input   logic        dram_rvalid
);

cpu_pipeline cpu_pipeline(
    .clk(clk),
    .rst(),

    .imem_addr(),
    .imem_rmask(),
    .imem_rdata(),
    .imem_resp(),

    .dmem_addr(),
    .dmem_rmask(),
    .dmem_wmask(),
    .dmem_rdata(),
    .dmem_wdata(),
    .dmem_resp(),

    .pkt_valid(),
    .pkt_len(),
    .pkt_pop(),
    .pkt_addr(),
    .pkt_rdata()
);


endmodule : cpu
