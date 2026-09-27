/*
    MODULE DESCRIPTION
    
    Interfaces with caches and DRAM to simplify memory accesses
    Can service multiple caches out of order
    Cannot input/output multiple caches in the same cycle

    INTERFACE NOTES:
    - INPUTS HAVE TO STAY CONSISTENT UNTIL ACC IS HIGH

    TODO:
    - TAKE INTO ACCOUNT INPUT DRAM_RADDR to make sure that we can service out of order (passthrough is fine, arbiter will handle)
    - Separate frontend and backend state machines so we can service out of order
    
*/

module cache_adapter_nb
import cache_types::*;
#(
    parameter UFP_DATA_WIDTH = 256,
    parameter DRAM_DATA_WIDTH = 64
)(
    input   logic           clk,
    input   logic           rst,

    //Memory signals coming from Cache
    input   logic   [31:0]                  ufp_addr,
    input   logic                           ufp_read,
    input   logic                           ufp_write,
    input   logic   [UFP_DATA_WIDTH-1:0]    ufp_wdata,
    output  logic                           ufp_acc,

    //Output signals
    output  logic                           ufp_resp,
    output  logic   [31:0]                  ufp_raddr,
    output  logic   [UFP_DATA_WIDTH-1:0]    ufp_rdata,       
    
    //DRAM Signals
    output  logic   [31:0]                  dram_addr,
    output  logic                           dram_read,
    output  logic                           dram_write,
    output  logic   [DRAM_DATA_WIDTH-1:0]   dram_wdata,
    input   logic                           dram_ready,
    input   logic   [31:0]                  dram_raddr,
    input   logic   [DRAM_DATA_WIDTH-1:0]   dram_rdata,
    input   logic                           dram_rvalid
);

    localparam total_counts = UFP_DATA_WIDTH/DRAM_DATA_WIDTH;       //Assumed to be a power of 2

    //Registered Outputs
    logic   [UFP_DATA_WIDTH-1:0]    ufp_rdata_r;
    logic   [UFP_DATA_WIDTH-1:0]    ufp_rdata_r_next;

    logic [$clog2(total_counts)-1:0] counter_w;
    logic [$clog2(total_counts)-1:0] counter_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            counter_w <= '0;
            counter_r <= '0;
            ufp_rdata_r <= '0;
        end else begin
            if (ufp_write & dram_ready) begin
                counter_w <= counter_w + 1'b1;
            end else if (ufp_acc) begin
                counter_w <= '0;
            end

            if (dram_rvalid) begin
                counter_r <= counter_r + 1'd1;
            end

            ufp_rdata_r <= ufp_rdata_r_next;
        end 
    end


    //Set outputs combinationally regardless of state
    always_comb begin
        dram_addr = '0;
        dram_read = '0;
        dram_write = '0;
        dram_wdata = '0;
        if (ufp_read) begin
            dram_addr = {ufp_addr[31:5], 5'd0};
            dram_read = '1;
        end else if (ufp_write) begin
            dram_addr = {ufp_addr[31:5], 5'd0};
            dram_write = '1;
            dram_wdata = ufp_wdata[DRAM_DATA_WIDTH*counter_w +: DRAM_DATA_WIDTH]; 
        end

        if (ufp_write) begin
            ufp_acc = (dram_ready & (counter_w == ($clog2(total_counts))'(total_counts-1'd1)));
        end else begin
            ufp_acc = dram_ready;
        end
    end

    //Handle Outputs
    always_comb begin
        ufp_raddr = '0;
        ufp_resp = '0;

        ufp_rdata_r_next = ufp_rdata_r;

        if (dram_rvalid) begin
            ufp_rdata_r_next[DRAM_DATA_WIDTH*counter_r +: DRAM_DATA_WIDTH] = dram_rdata;
        end

        if ((counter_r == ($clog2(total_counts))'(total_counts-1'd1)) && dram_rvalid) begin
            ufp_resp = '1;
            ufp_raddr = dram_raddr;
        end

        ufp_rdata = ufp_rdata_r_next;
    end

endmodule
