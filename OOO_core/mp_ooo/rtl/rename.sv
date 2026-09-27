/*
    MODULE DESCRIPTION

    RENAME

    NOTE: RENAME DOESNT WORK WITH SUPERSCALAR IF RD = 0;
*/

module rename 
import params::*;
import rv32im_types::*;
#(

)(
    // input logic clk,
    input logic rst,
    
    //Free list
    output logic [BACKEND_WIDTH-1:0] rn_fl_req,
    input logic [PRF_DEPTH_LOG2-1:0] fl_rn_rd_p_addr [BACKEND_WIDTH],
    input logic fl_rn_empty,

    //RAT in/out
    output logic [4:0] rn_rat_rs1_addr[BACKEND_WIDTH],
    output logic [4:0] rn_rat_rs2_addr[BACKEND_WIDTH],
    output logic [4:0] rn_rat_rd_addr[BACKEND_WIDTH],
    output logic rn_rat_rd_rat_we[BACKEND_WIDTH],
    input logic [PRF_DEPTH_LOG2-1:0] rat_rn_rs1_p_addr[BACKEND_WIDTH],
    input logic [PRF_DEPTH_LOG2-1:0] rat_rn_rs2_p_addr[BACKEND_WIDTH],

    //Backpressure
    input logic rn_dp_bp,
    output logic id_rn_bp,

    // Commit
    input logic [BR_MASK_LEN-1:0] mask_clear,

    //Output logic Checkpoint
    output logic checkpoint [BACKEND_WIDTH],
    output logic [$clog2(BR_MASK_LEN):0] checkpoint_addr[BACKEND_WIDTH],
    
    input id_rn_stage_reg_t id_rn_stage_reg [BACKEND_WIDTH],
    output rn_dp_stage_reg_t rn_dp_stage_reg_n [BACKEND_WIDTH]
);
    
    logic inst_valid [BACKEND_WIDTH];
    logic   [4:0]   rs1_addr[BACKEND_WIDTH];
    logic   [4:0]   rs2_addr[BACKEND_WIDTH];
    logic   [4:0]   rd_addr[BACKEND_WIDTH];
    logic should_rename [BACKEND_WIDTH];            //Don't rename when 0, or when backpressured or fl is empty

    
    always_comb begin
        if (rst) begin
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                rn_rat_rs1_addr  [s]   = '0;
                rn_rat_rs2_addr  [s]   = '0;
                rn_rat_rd_addr   [s]   = '0;
                should_rename    [s]   = '0;
                rn_rat_rd_rat_we [s]   = '0; 
                rn_fl_req        [s]   = '0;
                checkpoint       [s]   = '0;
                checkpoint_addr  [s]   = '0;
            end
            id_rn_bp = '1;
        end else begin
            
            id_rn_bp = (rn_dp_bp | fl_rn_empty) & inst_valid[0];
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                rn_rat_rs1_addr[s] = rs1_addr[s];
                rn_rat_rs2_addr[s] = rs2_addr[s];
                rn_rat_rd_addr[s] = rd_addr[s];
                should_rename[s] = inst_valid[s] & (rd_addr[s] != '0);
                rn_rat_rd_rat_we[s] = should_rename[s];
                rn_fl_req[s] = should_rename[s];
                checkpoint[s] = id_rn_stage_reg[s].checkpoint;
                checkpoint_addr[s] = id_rn_stage_reg[s].mask_addr;
            end
        end
    end
    
    //Stage Registers
    always_comb begin
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            rn_dp_stage_reg_n[s].rvfi_stuff    =  id_rn_stage_reg[s].rvfi_stuff;
            rn_dp_stage_reg_n[s].rvfi_stuff.commit    =  id_rn_stage_reg[s].rvfi_stuff.commit & !id_rn_bp;
            rn_dp_stage_reg_n[s].fu_type       =  id_rn_stage_reg[s].fu_type;
            rn_dp_stage_reg_n[s].fu_op         =  id_rn_stage_reg[s].fu_op;
            rn_dp_stage_reg_n[s].fu_out_sel    =  id_rn_stage_reg[s].fu_out_sel;
            rn_dp_stage_reg_n[s].fu_in1        =  id_rn_stage_reg[s].fu_in1;
            rn_dp_stage_reg_n[s].fu_in2        =  id_rn_stage_reg[s].fu_in2;
            rn_dp_stage_reg_n[s].imm           =  id_rn_stage_reg[s].imm;

            rn_dp_stage_reg_n[s].fl_rn_rd_p_addr     =  (rd_addr[s] == '0) ? '0 : fl_rn_rd_p_addr[s];
            rn_dp_stage_reg_n[s].rat_rn_rs1_p_addr   =  rat_rn_rs1_p_addr[s];
            rn_dp_stage_reg_n[s].rat_rn_rs2_p_addr   =  rat_rn_rs2_p_addr[s];

            rn_dp_stage_reg_n[s].br_mask            = id_rn_stage_reg[s].br_mask & mask_clear;
            rn_dp_stage_reg_n[s].prediction         = id_rn_stage_reg[s].prediction;
            rn_dp_stage_reg_n[s].prediction_target  = id_rn_stage_reg[s].prediction_target;
            rn_dp_stage_reg_n[s].mask_addr          = id_rn_stage_reg[s].mask_addr;
            rn_dp_stage_reg_n[s].checkpoint         = id_rn_stage_reg[s].checkpoint;

            rn_dp_stage_reg_n[s].pht_counter    = id_rn_stage_reg[s].pht_counter;
            rn_dp_stage_reg_n[s].pht_index          = id_rn_stage_reg[s].pht_index;
            
            rn_dp_stage_reg_n[s].mask_addr          = id_rn_stage_reg[s].mask_addr;
        end
    end

    //Aliases
    always_comb begin
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            inst_valid [s] = id_rn_stage_reg[s].rvfi_stuff.commit;
            rs1_addr   [s] = id_rn_stage_reg[s].rvfi_stuff.rs1_addr;
            rs2_addr   [s] = id_rn_stage_reg[s].rvfi_stuff.rs2_addr;
            rd_addr    [s] = id_rn_stage_reg[s].rvfi_stuff.rd_addr;  
        end
    end

endmodule   
