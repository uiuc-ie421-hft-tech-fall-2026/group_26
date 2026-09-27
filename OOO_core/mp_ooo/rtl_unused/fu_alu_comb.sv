module fu_alu_comb
import rv32im_types::*;
import params::*;
(   
    input  logic clk,
    input  logic rst,
    input  rs_fu_stage_reg_t alu_rs_fu_stage_reg,
    input  logic [BR_MASK_LEN-1:0] mask_clear,
    output monitor_struct_t cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr,
    output logic [BR_MASK_LEN-1:0]    cdb_br_mask
);
    logic [2:0]  fu_op;
    logic        fu_out_sel;
    logic [31:0] a, b;
    logic [31:0] alu_out;
    logic        cmp_out;
    logic [31:0] fu_out;

    assign fu_op      = alu_rs_fu_stage_reg.fu_op;
    assign fu_out_sel = alu_rs_fu_stage_reg.fu_out_sel;
    assign a          = alu_rs_fu_stage_reg.a;
    assign b          = alu_rs_fu_stage_reg.b;

    assign fu_out = fu_out_sel ? alu_out : {31'd0, cmp_out};

    always_comb begin
        unique case (fu_op)
            alu_op_add      : alu_out = a +   b;
            alu_op_sll      : alu_out = a <<  b[4:0];
            alu_op_sra      : alu_out = unsigned'(signed'(a) >>> b[4:0]);
            alu_op_sub      : alu_out = a -   b;
            alu_op_xor_slt  : alu_out = a ^   b;
            alu_op_srl      : alu_out = a >>  b[4:0];
            alu_op_or_sltu  : alu_out = a |   b;
            alu_op_and      : alu_out = a &   b;
            default         : alu_out = '0;
        endcase
        unique case (fu_op[0])
            1'b0 : cmp_out = (signed'(a) <  signed'(b));
            1'b1 : cmp_out = (a <  b);
        endcase
    end

    always_comb begin
        cdb_rvfi_stuff         = alu_rs_fu_stage_reg.rvfi_stuff;
        cdb_rvfi_stuff.rd_data = fu_out;
        cdb_rd_p_addr          = alu_rs_fu_stage_reg.rvfi_stuff.commit ? alu_rs_fu_stage_reg.rd_p_addr : '0;
        cdb_rob_addr           = alu_rs_fu_stage_reg.rvfi_stuff.commit ? alu_rs_fu_stage_reg.rob_addr  : '0;
        cdb_br_mask            = alu_rs_fu_stage_reg.br_mask & mask_clear;
    end
endmodule
