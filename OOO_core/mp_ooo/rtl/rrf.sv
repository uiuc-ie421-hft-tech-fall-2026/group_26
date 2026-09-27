/*
    MODULE DESCRIPTION

    RETIRED REGISTER FILE

    MAPS ARCHITECTURAL REGISTER FILE TO MOST RECENT COMMITTED PHYSICAL REGISTER FILE
    COMMITTED BY ROB
*/

module rrf 
import params::*;
#(
    parameter DATA_WIDTH = PRF_DEPTH_LOG2
)(
    input   logic           clk,
    input   logic           rst,
    input   logic           regf_we[COMMIT_WIDTH],
    input   logic   [DATA_WIDTH-1:0]  rd_data[COMMIT_WIDTH],
    input   logic   [4:0]   rs1_addr[COMMIT_WIDTH], rd_addr[COMMIT_WIDTH],
    output  logic   [DATA_WIDTH-1:0]  rs1_data[COMMIT_WIDTH]
);

    logic   [DATA_WIDTH-1:0]  data [31:1];
    
    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 1; i < 32; i++) begin
                data[i] <= DATA_WIDTH'(i);
            end
        end else begin
            for (integer unsigned i = 0; i < COMMIT_WIDTH; i++) begin
                if (regf_we[i] && rd_addr[i] != '0)
                    data[rd_addr[i]] <= rd_data[i];
            end
        end
    end

    always_comb begin
        for (integer unsigned i = 0; i < COMMIT_WIDTH; i++) begin
            rs1_data[i] = (rs1_addr[i] == '0) ? '0 : data[rs1_addr[i]];
            
            /*
                For superscalar, we need some kind of forwarding
                Lets say before committing x1 maps to p1
                add x1, x1, x1 -> lets say x1 maps to p2 here
                add x1, x1, x1 -> and lets say the last one maps to p3

                We want to queue p1 and p2 on the freelist, instead of p1 and p1
            */

            for (integer unsigned j = 0; j < i; j++) begin
                if (regf_we[j] && rd_addr[j] == rs1_addr[i] && rs1_addr[i] != '0)
                    rs1_data[i] = rd_data[j];
            end
        end
    end
    
endmodule : rrf
