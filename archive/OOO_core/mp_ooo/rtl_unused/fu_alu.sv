/*
    MODULE DESCRIPTION

    ALU

    ADD, SHIFTS, SUB, XOR, OR, AND, SLTU, SLT
*/

module fu_alu 
import rv32im_types::*;
import params::*;
(   
    input logic clk,
    input logic rst,
    input rs_fu_stage_reg_t alu_rs_fu_stage_reg,

    input logic [BR_MASK_LEN-1:0] mask_clear,

    output monitor_struct_t cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr,
    output logic [BR_MASK_LEN-1:0] cdb_br_mask
);

    logic [2:0]                stage1_fu_op;
    logic                      stage1_fu_out_sel;
    logic [31:0]               stage1_a, stage1_b;
    monitor_struct_t           stage1_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] stage1_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0]   stage1_rob_addr;
    logic [BR_MASK_LEN-1:0]    stage1_br_mask;

    always_ff @(posedge clk) begin
        if (rst) begin
            stage1_fu_op      <= '0;
            stage1_fu_out_sel <= '0;
            stage1_a          <= '0;
            stage1_b          <= '0;
            stage1_rvfi_stuff <= '0;
            stage1_rd_p_addr  <= '0;
            stage1_rob_addr   <= '0;
            stage1_br_mask    <= '0;
        end else begin
            stage1_fu_op      <= alu_rs_fu_stage_reg.fu_op;
            stage1_fu_out_sel <= alu_rs_fu_stage_reg.fu_out_sel;
            stage1_a          <= alu_rs_fu_stage_reg.a;
            stage1_b          <= alu_rs_fu_stage_reg.b;
            stage1_rvfi_stuff <= alu_rs_fu_stage_reg.rvfi_stuff;
            stage1_rd_p_addr  <= alu_rs_fu_stage_reg.rd_p_addr;
            stage1_rob_addr   <= alu_rs_fu_stage_reg.rob_addr;
            stage1_br_mask    <= alu_rs_fu_stage_reg.br_mask & mask_clear;
        end
    end

    logic [31:0] alu_out;
    logic        cmp_out;
    logic [31:0] fu_out;

    assign fu_out = stage1_fu_out_sel ? alu_out : {31'd0, cmp_out};

    always_comb begin
        unique case (stage1_fu_op)
            alu_op_add      : alu_out = stage1_a +   stage1_b;
            alu_op_sll      : alu_out = stage1_a <<  stage1_b[4:0];
            alu_op_sra      : alu_out = unsigned'(signed'(stage1_a) >>> stage1_b[4:0]);
            alu_op_sub      : alu_out = stage1_a -   stage1_b;
            alu_op_xor_slt  : alu_out = stage1_a ^   stage1_b;
            alu_op_srl      : alu_out = stage1_a >>  stage1_b[4:0];
            alu_op_or_sltu  : alu_out = stage1_a |   stage1_b;
            alu_op_and      : alu_out = stage1_a &   stage1_b;
            default         : alu_out = '0;
        endcase

        unique case (stage1_fu_op[0])
            1'b0 : cmp_out = (signed'(stage1_a) <  signed'(stage1_b));
            1'b1 : cmp_out = (stage1_a <  stage1_b);
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cdb_rvfi_stuff <= '0;
            cdb_rd_p_addr  <= '0;
            cdb_rob_addr   <= '0;
            cdb_br_mask    <= '0;
        end else begin
            cdb_rvfi_stuff          <= stage1_rvfi_stuff;
            cdb_rvfi_stuff.rd_data  <= fu_out;
            cdb_rd_p_addr           <= stage1_rd_p_addr;
            cdb_rob_addr            <= stage1_rob_addr;
            cdb_br_mask             <= stage1_br_mask & mask_clear;
        end
    end

endmodule
