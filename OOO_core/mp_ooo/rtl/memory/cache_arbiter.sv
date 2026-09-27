module cache_arbiter
import cache_types::*;
import params::*;
#(
    LINE_SIZE = CACHE_LINE_SIZE
)(
    input   logic                       clk,
    input   logic                       rst,
    
    output  logic   [31:0]              dfp_addr,
    output  logic                       dfp_read,
    output  logic                       dfp_write,
    output  logic   [LINE_SIZE-1:0]     dfp_wdata,
    input   logic                       dfp_acc,
    input   logic                       dfp_resp,
    input   logic   [31:0]              dfp_raddr,
    input   logic   [LINE_SIZE-1:0]     dfp_rdata,

    input   logic   [31:0]              icache_addr,
    input   logic                       icache_read,
    input   logic                       icache_prio,
    output  logic                       icache_acc,

    input   logic   [31:0]              dcache_addr,
    input   logic                       dcache_read,
    input   logic                       dcache_write,
    input   logic   [LINE_SIZE-1:0]     dcache_wdata,
    output  logic                       dcache_acc,

    output  logic                       ufp_resp,
    output  logic   [LINE_SIZE-1:0]     ufp_rdata,
    output  logic   [31:0]              ufp_raddr
);
    logic dcache_servicing, dcache_servicing_next;
    logic icache_present, dcache_present;

    always_ff @(posedge clk) begin
        if (rst) dcache_servicing <= 1'b0;
        else     dcache_servicing <= dcache_servicing_next;
    end

    assign ufp_resp  = dfp_resp;
    assign ufp_rdata = dfp_rdata;
    assign ufp_raddr = dfp_raddr;

    // Selection: depends ONLY on registered state + cache request bits.
    // No dependency on dfp_acc -> breaks the loop.
    always_comb begin
        icache_present = 1'b0;
        dcache_present = 1'b0;
        if (dcache_servicing) begin
            dcache_present = 1'b1;             // locked to dcache mid-request
        end else if (icache_read & icache_prio) begin
            icache_present = 1'b1;             // icache priority
        end else if (dcache_read | dcache_write) begin
            dcache_present = 1'b1;
        end else if (icache_read) begin
            icache_present = 1'b1;
        end
    end

    // Memory request driven by selection only.
    always_comb begin
        dfp_addr  = '0;
        dfp_read  = 1'b0;
        dfp_write = 1'b0;
        dfp_wdata = '0;
        if (icache_present) begin
            dfp_addr = icache_addr;
            dfp_read = 1'b1;
        end else if (dcache_present) begin
            dfp_addr  = dcache_addr;
            dfp_read  = dcache_read;
            dfp_write = dcache_write;
            dfp_wdata = dcache_wdata;
        end
    end

    // Acks: dfp_acc only fans out to _acc, not back to dfp_read/dfp_write.
    assign icache_acc = icache_present & dfp_acc;
    assign dcache_acc = dcache_present & dfp_acc;

    // Lock dcache_servicing iff we started a dcache req that wasn't accepted this cycle.
    always_comb begin
        dcache_servicing_next = dcache_servicing;
        if (dcache_servicing) begin
            if (dfp_acc) dcache_servicing_next = 1'b0;
        end else if (dcache_present & !dfp_acc) begin
            dcache_servicing_next = 1'b1;
        end
    end
endmodule
