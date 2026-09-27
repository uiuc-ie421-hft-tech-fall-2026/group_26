/*
    MODULE DESCRIPTION

    REGISTER ALIAS TABLE

    MAPS ARCHITECTURAL REGISTER TO MOST RECENT RENAMED REGISTER
*/

module rat 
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

    logic   [DATA_WIDTH-1:0]  data [31:1];
    logic   [DATA_WIDTH-1:0]  data_checkpoint [BR_MASK_LEN][31:1];

    logic        rat_we [31:1];
    logic [DATA_WIDTH-1:0] rat_wd [31:1];
    logic        cp_we [BR_MASK_LEN];
    logic [DATA_WIDTH-1:0] cp_wd  [BR_MASK_LEN][31:1];
    
    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 1; i < 32; i++)
                data[i] <= DATA_WIDTH'(i);
            for (integer unsigned i = 0; i < BR_MASK_LEN; i++)
                for (integer unsigned j = 1; j < 32; j++)
                    data_checkpoint[i][j] <= '0;
        end else begin
            // Main RAT: only write entries that changed
            for (integer unsigned i = 1; i < 32; i++) begin
                if (rat_we[i])
                    data[i] <= rat_wd[i];
            end

            // Checkpoints: only write the bank being snapshotted
            for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
                for (integer unsigned k = 0; k < BACKEND_WIDTH; k++) begin
                    if (cp_we[i]) begin
                        for (integer unsigned j = 1; j < 32; j++)
                            data_checkpoint[i][j] <= rat_wd[j];
                    end
                end
            end
        end
    end

    always_comb begin
        for (integer unsigned i = 1; i < 32; i++) begin
            rat_we[i] = 1'b0;
            rat_wd[i] = data[i];
        end

        for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
            cp_we[i] = 1'b0;
            for (integer unsigned j = 1; j < 32; j++)
                cp_wd[i][j] = '0;
        end

        for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
            rs1_data[i] = (rs1_addr[i] == '0) ? '0 : data[rs1_addr[i]];

            /*
                For superscalar, we need some kind of forwarding
                add x1, x1, x1 -> add p2, p1, p1
                add x1, x1, x1 -> add p3, p2, p2, without forwarding it becomes add p2, p1, p1
            */
            
            for (integer unsigned j = 0; j < i; j++) begin
                if (regf_we[j] && rd_addr[j] != '0 && rd_addr[j] == rs1_addr[i])
                    rs1_data[i] = rd_data[j];
            end

            rs2_data[i] = (rs2_addr[i] == '0) ? '0 : data[rs2_addr[i]];

            for (integer unsigned j = 0; j < i; j++) begin
                if (regf_we[j] && rd_addr[j] != '0 && rd_addr[j] == rs2_addr[i])
                    rs2_data[i] = rd_data[j];
            end

            if (!id_rn_bp && regf_we[i] && rd_addr[i] != '0) begin
                rat_we[rd_addr[i]] = 1'b1;
                rat_wd[rd_addr[i]] = rd_data[i];
            end

            /*
                Superscalar checkpointing
                br, add
                checkpoint after issuing br
            */
            
            if (!id_rn_bp && checkpoint[i]) begin
                cp_we[checkpoint_addr[i][$clog2(BR_MASK_LEN)-1:0]] = 1'b1;
                for (integer unsigned j = 1; j < 32; j++)
                    cp_wd[checkpoint_addr[i][$clog2(BR_MASK_LEN)-1:0]][j] = rat_wd[j];
            end
        end

        //Flush always gets prioritized
        if (flush) begin
            for (integer unsigned i = 1; i < 32; i++) begin
                rat_we[i] = 1'b1;
                rat_wd[i] = data_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]][i];
            end
        end
    end
    
endmodule : rat
