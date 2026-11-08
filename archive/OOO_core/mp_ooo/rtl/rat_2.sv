/*
    MODULE DESCRIPTION

    REGISTER ALIAS TABLE

    MAPS ARCHITECTURAL REGISTER TO MOST RECENT RENAMED REGISTER
*/

module rat_2
import params::*;
#(
    parameter DATA_WIDTH = PRF_DEPTH_LOG2
)(
    input   logic           clk,
    input   logic           rst,
    input   logic           regf_we [BACKEND_WIDTH],
    input   logic   [DATA_WIDTH-1:0]  rd_data[BACKEND_WIDTH],
    input   logic   [4:0]   rs1_addr [BACKEND_WIDTH],
    input   logic   [4:0]   rs2_addr [BACKEND_WIDTH], 
    input   logic   [4:0]   rd_addr [BACKEND_WIDTH],
    output  logic   [DATA_WIDTH-1:0]  rs1_data[BACKEND_WIDTH], 
    output  logic   [DATA_WIDTH-1:0]  rs2_data[BACKEND_WIDTH],

    input logic id_rn_bp,

    //Flush logic
    input logic flush, 
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    //Checkpoint logic
    input logic checkpoint[BACKEND_WIDTH],
    input logic [$clog2(BR_MASK_LEN):0] checkpoint_addr[BACKEND_WIDTH]
);

    logic [DATA_WIDTH-1:0] data [31:1];
    logic [DATA_WIDTH-1:0] data_checkpoint [BR_MASK_LEN][31:1];

    // Forwarding chain (wires only, not flopped)
    logic [DATA_WIDTH-1:0] data_next [31:1];

    // Per-slot snapshot for checkpoint capture (wires only)
    logic [DATA_WIDTH-1:0] checkpoint_snap [BACKEND_WIDTH][31:1];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 1; i < 32; i++) begin
                data[i] <= DATA_WIDTH'(i);
            end
            for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
                for (integer unsigned j = 1; j < 32; j++) begin
                    data_checkpoint[i][j] <= '0;
                end
            end
        end else begin
            // Data update — gated per-register
            if (flush) begin
                for (integer unsigned i = 1; i < 32; i++) begin
                    data[i] <= data_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]][i];
                end
            end else if (!id_rn_bp) begin
                for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
                    if (regf_we[i] && rd_addr[i] != '0) begin
                        data[rd_addr[i]] <= rd_data[i];
                    end
                end
            end

            // Checkpoint update — gated per-checkpoint
            if (!id_rn_bp && !flush) begin
                for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
                    if (checkpoint[i]) begin
                        for (integer unsigned j = 1; j < 32; j++) begin
                            data_checkpoint[checkpoint_addr[i][$clog2(BR_MASK_LEN)-1:0]][j] <= checkpoint_snap[i][j];
                        end
                    end
                end
            end
        end
    end

    always_comb begin
        for (integer unsigned j = 1; j < 32; j++)
            data_next[j] = data[j];

        for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
            // Read with implicit forwarding — data_next already has prior slots' writes
            rs1_data[i] = (rs1_addr[i] == '0) ? '0 : data_next[rs1_addr[i]];
            rs2_data[i] = (rs2_addr[i] == '0) ? '0 : data_next[rs2_addr[i]];

            // Apply this slot's write into the chain
            if (regf_we[i] && rd_addr[i] != '0)
                data_next[rd_addr[i]] = rd_data[i];

            // Snapshot state after this slot's write (for checkpoint)
            for (integer unsigned j = 1; j < 32; j++)
                checkpoint_snap[i][j] = data_next[j];
        end
    end
    
endmodule : rat_2
