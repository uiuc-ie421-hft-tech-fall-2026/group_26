/*
    MODULE DESCRIPTION

    Dispatches to correct reservation station
*/

module dispatch 
import params::*;
import rv32im_types::*;
(
    // input logic clk, 
    input logic rst,
    
    //To ROB
    output logic [BACKEND_WIDTH-1:0] dp_rob_insert,
    input logic [ROB_DEPTH_LOG2:0] rob_dp_addr [BACKEND_WIDTH],
    
    //To PRF
    output logic   [PRF_DEPTH_LOG2-1:0] dp_prf_rs1_vr_addr[BACKEND_WIDTH], 
    output logic   [PRF_DEPTH_LOG2-1:0] dp_prf_rs2_vr_addr[BACKEND_WIDTH],

    input  logic   [31:0]               prf_dp_rs1_data   [BACKEND_WIDTH],
    input  logic   [31:0]               prf_dp_rs2_data   [BACKEND_WIDTH],
    input  logic   prf_dp_rs1_vr[BACKEND_WIDTH], 
    input  logic   prf_dp_rs2_vr[BACKEND_WIDTH],
    
    //From CDB
    input  logic cdb_valid [CDB_NUM-1],
    input  logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr [CDB_NUM-1],
    input  logic [31:0] cdb_rd_data [CDB_NUM-1],

    //To Reserveration stations
    output logic [BACKEND_WIDTH-1:0] rs_alu_sel,
    output logic [BACKEND_WIDTH-1:0] rs_br_sel,
    output logic [BACKEND_WIDTH-1:0] rs_muldiv_sel,
    output logic [BACKEND_WIDTH-1:0] rs_lq_sel,
    output logic [BACKEND_WIDTH-1:0] rs_sq_sel,
    
    //Backpressure
    input logic rob_bp, //ROB is full 
    input logic dp_rs_alu_bp,
    input logic dp_rs_br_bp,
    input logic dp_rs_muldiv_bp,
    input logic dp_rs_lq_bp,
    input logic dp_rs_sq_bp,
    output logic rn_dp_bp,
    output logic dp_rs_stall,

    // Output to RS_LSQ
    output logic checkpoint[BACKEND_WIDTH], 
    output logic [$clog2(BR_MASK_LEN):0]checkpoint_addr [BACKEND_WIDTH], 

    // Commit
    input logic [BR_MASK_LEN-1:0] mask_clear,
    
    input rn_dp_stage_reg_t rn_dp_stage_reg [BACKEND_WIDTH],
    output dp_rob_stage_reg_t dp_rob_stage_reg_n[BACKEND_WIDTH],
    output dp_res_stage_reg_t dp_res_stage_reg_n[BACKEND_WIDTH]
);

    fu_type_t fu_type [BACKEND_WIDTH];
    logic inst_valid [BACKEND_WIDTH];
    logic match_stall[BACKEND_WIDTH];

    logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr[BACKEND_WIDTH];
    logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr[BACKEND_WIDTH];

    logic rs1_v[BACKEND_WIDTH], rs1_v_cdb[BACKEND_WIDTH];
    logic rs2_v[BACKEND_WIDTH], rs2_v_cdb[BACKEND_WIDTH];
    logic [31:0] rs1_cdb_data [BACKEND_WIDTH];
    logic [31:0] rs2_cdb_data [BACKEND_WIDTH];

    always_comb begin
        if (rst) begin
            
            dp_rs_stall = '1;
            for(integer unsigned i = 0; i< BACKEND_WIDTH; i++)begin
                dp_rob_insert   [i] = '0;
                rs_alu_sel      [i] = '0;
                rs_br_sel       [i] = '0;
                rs_muldiv_sel   [i] = '0;
                rs_lq_sel       [i] = '0;
                rs_sq_sel       [i] = '0;
                dp_prf_rs1_vr_addr     [i] = '0;
                dp_prf_rs2_vr_addr     [i] = '0;
                rs1_v           [i] = '0;
                rs2_v           [i] = '0;
                rs1_v_cdb       [i] = '0;
                rs2_v_cdb       [i] = '0; 
                match_stall     [i] = '1;
                rs1_cdb_data    [i] = '0;
                rs2_cdb_data    [i] = '0;
            end
            rn_dp_bp = '1;
            
        end else begin     
            for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
                dp_prf_rs1_vr_addr[i] = rs1_p_addr[i];
                dp_prf_rs2_vr_addr[i] = rs2_p_addr[i];
            end
            
            dp_rs_stall = rob_bp;
            for(integer unsigned i = 0; i < BACKEND_WIDTH; i++)begin
                match_stall     [i] = '0;
                unique case (fu_type[i])
                    fu_type_alu     : begin 
                        match_stall[i] = dp_rs_alu_bp;
                    end    
                    fu_type_br      : begin 
                        match_stall[i] = dp_rs_br_bp;
                    end
                    fu_type_muldiv  : begin 
                        match_stall[i] = dp_rs_muldiv_bp;
                    end
                    fu_type_mem     : begin 
                        if ((rn_dp_stage_reg[i].fu_op == mem_op_sb) | (rn_dp_stage_reg[i].fu_op == mem_op_sh) | (rn_dp_stage_reg[i].fu_op == mem_op_sw)) begin
                            match_stall[i] = dp_rs_sq_bp;
                        end else begin
                            match_stall[i] = dp_rs_lq_bp;
                        end
                    end
                endcase
                dp_rs_stall = dp_rs_stall | match_stall[i];      
            end

            for(integer unsigned i = 0; i < BACKEND_WIDTH; i++)begin
                rs_alu_sel      [i] = '0;
                rs_br_sel       [i] = '0;
                rs_muldiv_sel   [i] = '0;
                rs_sq_sel       [i] = '0;
                rs_lq_sel       [i] = '0;
                unique case (fu_type[i])
                    fu_type_alu     : begin 
                        rs_alu_sel[i] = inst_valid[i];
                    end    
                    fu_type_br      : begin 
                        rs_br_sel[i] = inst_valid[i]; 
                    end
                    fu_type_muldiv  : begin 
                        rs_muldiv_sel[i] = inst_valid[i];
                    end
                    fu_type_mem     : begin 
                        if (rn_dp_stage_reg[i].rvfi_stuff.inst[6:0] == op_b_store)begin
                            rs_sq_sel[i] = inst_valid[i];
                        end else begin
                            rs_lq_sel[i] = inst_valid[i];
                        end
                    end
                endcase
                
                dp_rob_insert[i] = inst_valid[i];
            end

            //I don't think there is a case where inst_valid[0] is invalid and the rest are valid
            rn_dp_bp = inst_valid[0] & dp_rs_stall;   

            
            for (integer unsigned j = 0; j < BACKEND_WIDTH; j++) begin
                rs1_cdb_data[j] = '0;
                rs2_cdb_data[j] = '0;
                rs1_v_cdb[j] = '0;
                rs2_v_cdb[j] = '0;

                for (integer unsigned i = 0; i < unsigned'(CDB_NUM-1); i++) begin
                    if (cdb_rd_p_addr[i] == rs1_p_addr[j] & cdb_valid[i]) begin
                        rs1_v_cdb[j] = '1;
                        rs1_cdb_data[j] = cdb_rd_data[i];
                    end
                    if (cdb_rd_p_addr[i] == rs2_p_addr[j] & cdb_valid[i]) begin
                        rs2_v_cdb[j] = '1;
                        rs2_cdb_data[j] = cdb_rd_data[i];
                    end
                end

                rs1_v[j] = prf_dp_rs1_vr[j] | rs1_v_cdb[j];
                rs2_v[j] = prf_dp_rs2_vr[j] | rs2_v_cdb[j];
            end
        end
    end

    always_comb begin
        for(integer unsigned s = 0; s < BACKEND_WIDTH; s++)begin
            checkpoint[s] = rn_dp_stage_reg[s].checkpoint;
            checkpoint_addr[s] = rn_dp_stage_reg[s].mask_addr;
        end
    end

    //Stage Registers
    always_comb begin
        for(integer unsigned s = 0; s < BACKEND_WIDTH; s++)begin
            dp_rob_stage_reg_n[s].rvfi_stuff    = rn_dp_stage_reg[s].rvfi_stuff; //TODO: dont need to send all
            dp_rob_stage_reg_n[s].checkpoint    =  rn_dp_stage_reg[s].checkpoint;

            dp_res_stage_reg_n[s].rvfi_stuff    =  rn_dp_stage_reg[s].rvfi_stuff;
            dp_res_stage_reg_n[s].rvfi_stuff.rs1_data = prf_dp_rs1_data[s];
            dp_res_stage_reg_n[s].rvfi_stuff.rs2_data = prf_dp_rs2_data[s];

            if (rs1_v_cdb[s])
                dp_res_stage_reg_n[s].rvfi_stuff.rs1_data = rs1_cdb_data[s];

            if (rs2_v_cdb[s])
                dp_res_stage_reg_n[s].rvfi_stuff.rs2_data = rs2_cdb_data[s];

            dp_res_stage_reg_n[s].fu_op         =  rn_dp_stage_reg[s].fu_op;
            dp_res_stage_reg_n[s].fu_out_sel    =  rn_dp_stage_reg[s].fu_out_sel;
            dp_res_stage_reg_n[s].fu_in1        =  rn_dp_stage_reg[s].fu_in1;
            dp_res_stage_reg_n[s].fu_in2        =  rn_dp_stage_reg[s].fu_in2;
            dp_res_stage_reg_n[s].imm           =  rn_dp_stage_reg[s].imm;
            
            dp_res_stage_reg_n[s].rd_p_addr     =  rn_dp_stage_reg[s].fl_rn_rd_p_addr;
            dp_res_stage_reg_n[s].rs1_p_addr    =  rn_dp_stage_reg[s].rat_rn_rs1_p_addr;
            dp_res_stage_reg_n[s].rs2_p_addr    =  rn_dp_stage_reg[s].rat_rn_rs2_p_addr;
            
            dp_res_stage_reg_n[s].rs1_v         = rs1_v[s];
            dp_res_stage_reg_n[s].rs2_v         = rs2_v[s];

            dp_res_stage_reg_n[s].rob_addr      =  rob_dp_addr[s];

            dp_res_stage_reg_n[s].br_mask           = rn_dp_stage_reg[s].br_mask & mask_clear;
            dp_res_stage_reg_n[s].prediction        = rn_dp_stage_reg[s].prediction;
            dp_res_stage_reg_n[s].prediction_target = rn_dp_stage_reg[s].prediction_target;
            dp_res_stage_reg_n[s].mask_addr         = rn_dp_stage_reg[s].mask_addr;

            dp_res_stage_reg_n[s].pht_counter       = rn_dp_stage_reg[s].pht_counter;
            dp_res_stage_reg_n[s].pht_index         = rn_dp_stage_reg[s].pht_index;
        end
    
    end

    //Aliases
    always_comb begin
        for(integer unsigned i = 0; i < BACKEND_WIDTH; i++)begin
            fu_type[i] = rn_dp_stage_reg[i].fu_type;
            inst_valid[i] = rn_dp_stage_reg[i].rvfi_stuff.commit;
            rs1_p_addr[i] = rn_dp_stage_reg[i].rat_rn_rs1_p_addr;
            rs2_p_addr[i] = rn_dp_stage_reg[i].rat_rn_rs2_p_addr;
        end
    end
    
endmodule
