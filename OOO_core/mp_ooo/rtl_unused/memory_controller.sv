/*
    MODULE DESCRIPTION
    
    Interfaces with caches and DRAM to simplify memory accesses
    Cannot service multiple caches out of order
    Cannot input/output multiple caches in the same cycle

    TODO:
    - TAKE INTO ACCOUNT INPUT DRAM_RADDR to make sure that we can service out of order (passthrough is fine, arbiter will handle)
    
*/

module memory_controller 
import cache_types::*;
#(
    parameter CACHE_NUM = 2,
    parameter UFP_DATA_WIDTH = 256,
    parameter DRAM_DATA_WIDTH = 64
)(
    input   logic           clk,
    input   logic           rst,

    // Memory signals coming from Cache
    input   logic   [31:0]                  ufp_addr,
    input   logic                           ufp_read,
    input   logic                           ufp_write,
    input   logic   [UFP_DATA_WIDTH-1:0]    ufp_wdata,
    output  logic   [UFP_DATA_WIDTH-1:0]    ufp_rdata, 
    output  logic                           ufp_resp,       
    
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

    localparam total_counts = UFP_DATA_WIDTH/DRAM_DATA_WIDTH;

    logic [31:0] unused;
    assign unused = dram_raddr;

    //Latched Inputs
    logic   [31:0]                  ufp_addr_d;
    logic                           ufp_read_d;
    logic                           ufp_write_d;
    logic   [UFP_DATA_WIDTH-1:0]    ufp_wdata_d; //changed from 31:0 to UFP_DATA_WIDTH-1:0

    //Registered Outputs
    logic   [UFP_DATA_WIDTH-1:0]    ufp_rdata_r;
    logic   [UFP_DATA_WIDTH-1:0]    ufp_rdata_r_next;

    //State machine
    mem_ctrl_state_t mem_ctrl_state;
    mem_ctrl_state_t mem_ctrl_state_next;

    logic [$clog2(total_counts)-1:0] counter;

    always_ff @(posedge clk) begin
        if (rst) begin
            mem_ctrl_state <= mem_ctrl_state_idle; //Start at idle
            counter <= '0;
            ufp_rdata_r <= '0;
            ufp_addr_d <= '0; //resets for latched inputs, prob don't need?
            ufp_read_d <= '0;
            ufp_write_d <= '0;
            ufp_wdata_d <= '0;
        end else begin
            mem_ctrl_state <= mem_ctrl_state_next;
            ufp_rdata_r <= ufp_rdata_r_next;
        
            unique case (mem_ctrl_state) //counter logic
                mem_ctrl_state_idle: begin
                    counter <= '0;
                end
                mem_ctrl_state_write: begin
                    if (dram_ready) counter <= counter + 1'd1;
                end
                mem_ctrl_state_wait: begin
                    if (dram_rvalid) counter <= counter + 1'd1;
                end
                default: ;
            endcase

            unique case (mem_ctrl_state) //latch the inputs
                mem_ctrl_state_idle: begin
                    ufp_addr_d  <= ufp_addr;
                    ufp_read_d <= ufp_read;
                    ufp_write_d <= ufp_write;
                    ufp_wdata_d <= ufp_wdata;
                end
                default: ;
            endcase
        end 
    end

    //Handle State Transitions
    always_comb begin
        unique case(mem_ctrl_state)
            mem_ctrl_state_idle:begin
                if (ufp_read) mem_ctrl_state_next = mem_ctrl_state_read;
                else if (ufp_write) mem_ctrl_state_next = mem_ctrl_state_write;
                else mem_ctrl_state_next = mem_ctrl_state_idle;
            end
            mem_ctrl_state_read:begin
                if (dram_ready) mem_ctrl_state_next = mem_ctrl_state_wait;
                else mem_ctrl_state_next = mem_ctrl_state_read;
            end
            mem_ctrl_state_write:begin
                if (dram_ready && counter == 2'(total_counts-1'd1)) mem_ctrl_state_next = mem_ctrl_state_idle;
                else mem_ctrl_state_next = mem_ctrl_state_write;
            end
            mem_ctrl_state_wait:begin
                if (counter == 2'(total_counts-1'd1) && dram_rvalid) mem_ctrl_state_next = mem_ctrl_state_idle;
                else mem_ctrl_state_next = mem_ctrl_state_wait;
            end
            default: mem_ctrl_state_next = mem_ctrl_state_idle;
        endcase        
    end

    //Handle Outputs
    always_comb begin
        ufp_rdata = '0;
        ufp_resp = '0;
        dram_addr = '0;
        dram_read = '0;
        dram_write = '0;
        dram_wdata = '0;
        ufp_rdata_r_next = ufp_rdata_r;
        unique case(mem_ctrl_state) 
            mem_ctrl_state_idle: begin end
            
            mem_ctrl_state_read: begin
                dram_addr = {ufp_addr_d[31:5], 5'd0};
                dram_read = '1;
            end

            mem_ctrl_state_write: begin
                dram_addr = {ufp_addr_d[31:5], 5'd0};
                dram_write = '1;
                dram_wdata = ufp_wdata_d[DRAM_DATA_WIDTH*counter +: DRAM_DATA_WIDTH]; //changed to use the latched version

                if ((counter == 2'(total_counts-1'd1)) && dram_ready) begin
                    ufp_resp = '1; //once write is complete send a resp
                end
            end

            mem_ctrl_state_wait: begin
                if (dram_rvalid) begin
                    ufp_rdata_r_next[DRAM_DATA_WIDTH*counter +: DRAM_DATA_WIDTH] = dram_rdata;
                end
                if ((counter == 2'(total_counts-1'd1)) && dram_rvalid) begin
                    ufp_resp = '1;
                end

                ufp_rdata = ufp_rdata_r_next;
            end

            default: ;
        endcase
    end
    

endmodule