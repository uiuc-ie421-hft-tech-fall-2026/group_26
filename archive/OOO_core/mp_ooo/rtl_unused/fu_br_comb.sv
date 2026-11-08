module fu_br
import params::*;
import rv32im_types::*;
#(
    
)(
    input logic clk,
    input logic rst,
    
    input rs_fu_stage_reg_t br_rs_fu_stage_reg,
    
    output logic br_res,
    output logic mispredict,
    output logic [$clog2(BR_MASK_LEN):0] flush_addr,
    output logic [BR_MASK_LEN-1:0] flush_mask,
    output logic [31:0] fu_out, 
    output logic [31:0] br_target,
    output logic [63:0] ord_target,
    output logic cdb_is_br,
    output logic cdb_is_jalr
);
    logic inst_valid;
    logic [2:0]   fu_op;
    logic [31:0]  a, b;
    logic [31:0]  rs1_data, rs2_data;
    logic prediction;
    logic cmp;

    assign inst_valid = br_rs_fu_stage_reg.rvfi_stuff.commit;
    assign fu_op = br_rs_fu_stage_reg.fu_op;

    assign a = br_rs_fu_stage_reg.a;                                // pc or rs1_data
    assign b = br_rs_fu_stage_reg.b;                                // imm 
    assign rs1_data = br_rs_fu_stage_reg.rvfi_stuff.rs1_data;       
    assign rs2_data = br_rs_fu_stage_reg.rvfi_stuff.rs2_data;       
    assign prediction = br_rs_fu_stage_reg.prediction;              

    logic [31:0] br_dst;
    assign fu_out = br_rs_fu_stage_reg.rvfi_stuff.pc_next;          //pcp4
    assign ord_target = br_rs_fu_stage_reg.rvfi_stuff.order;
    assign flush_addr = br_rs_fu_stage_reg.mask_addr;
    assign flush_mask = br_rs_fu_stage_reg.br_mask;
     
    always_comb begin
        unique case (fu_op)
            br_op_beq : cmp = (rs1_data == rs2_data);
            br_op_bne : cmp = (rs1_data != rs2_data);
            br_op_blt : cmp = (signed'(rs1_data) <  signed'(rs2_data));
            br_op_bge : cmp = (signed'(rs1_data) >=  signed'(rs2_data));
            br_op_bltu: cmp = (rs1_data <  rs2_data);
            br_op_bgeu: cmp = (rs1_data >=  rs2_data);
            default       : cmp = '0;
        endcase
    end

    //Check prediction
    //If branch: flush when prediction mismatch
    //If jalr: flush when target mismatch OR we couldn't resolve in fetch2
    logic is_branch, mispredict_branch;
    logic is_jalr, mispredict_jalr;
    logic not_jal;
    
    assign is_jalr = (fu_op == br_op_jalr);
    assign not_jal = (fu_op != br_op_jal);
    assign is_branch = not_jal & !is_jalr;
    assign mispredict_branch = (prediction != cmp) & is_branch;
    assign mispredict_jalr =  ((prediction & (br_dst != br_rs_fu_stage_reg.prediction_target)) | (prediction == '0)) & is_jalr;
    assign mispredict = (mispredict_branch | mispredict_jalr) & inst_valid;

    assign cdb_is_br = !is_jalr & not_jal & inst_valid;
    assign cdb_is_jalr = is_jalr & inst_valid;

    assign br_res = !(is_branch & (cmp == '0));
    
    //Handle destination (new pc) and Jumps
    always_comb begin
        br_dst = a + b;     //Always PC + imm or rs1 + imm
        br_dst[1:0] = '0;
        br_target = br_res ? br_dst : br_rs_fu_stage_reg.rvfi_stuff.pc_next; 
    end
    
endmodule