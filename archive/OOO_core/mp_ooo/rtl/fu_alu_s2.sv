module fu_alu_s2
import rv32im_types::*;
import params::*;
(   
    input logic clk,
    input logic rst,
    input rs_fu_stage_reg_t alu_rs_fu_stage_reg,
    
    output monitor_struct_t cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr

);

    logic [31:0] alu_out;
    logic        cmp_out;
    logic [31:0] fu_out;

    assign fu_out = alu_rs_fu_stage_reg.fu_out_sel ? alu_out : {31'd0, cmp_out};

    always_comb begin
        unique case (alu_rs_fu_stage_reg.fu_op)
            alu_op_add      : alu_out = alu_rs_fu_stage_reg.a +   alu_rs_fu_stage_reg.b;
            alu_op_sll      : alu_out = alu_rs_fu_stage_reg.a <<  alu_rs_fu_stage_reg.b[4:0];
            alu_op_sra      : alu_out = unsigned'(signed'(alu_rs_fu_stage_reg.a) >>> alu_rs_fu_stage_reg.b[4:0]);
            alu_op_sub      : alu_out = alu_rs_fu_stage_reg.a -   alu_rs_fu_stage_reg.b;
            alu_op_xor_slt  : alu_out = alu_rs_fu_stage_reg.a ^   alu_rs_fu_stage_reg.b;
            alu_op_srl      : alu_out = alu_rs_fu_stage_reg.a >>  alu_rs_fu_stage_reg.b[4:0];
            alu_op_or_sltu  : alu_out = alu_rs_fu_stage_reg.a |   alu_rs_fu_stage_reg.b;
            alu_op_and      : alu_out = alu_rs_fu_stage_reg.a &   alu_rs_fu_stage_reg.b;
            default         : alu_out = '0;
        endcase

        unique case (alu_rs_fu_stage_reg.fu_op[0])
            1'b0 : cmp_out = (signed'(alu_rs_fu_stage_reg.a) <  signed'(alu_rs_fu_stage_reg.b));
            1'b1 : cmp_out = (alu_rs_fu_stage_reg.a <  alu_rs_fu_stage_reg.b);
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            cdb_rvfi_stuff <= '0;
            cdb_rd_p_addr  <= '0;
            cdb_rob_addr   <= '0;

        end else begin
            cdb_rvfi_stuff.commit           <= alu_rs_fu_stage_reg.rvfi_stuff.commit;
            if(alu_rs_fu_stage_reg.rvfi_stuff.commit)begin
                cdb_rvfi_stuff              <= alu_rs_fu_stage_reg.rvfi_stuff;
                cdb_rvfi_stuff.rd_data      <= fu_out;
                cdb_rd_p_addr               <= alu_rs_fu_stage_reg.rd_p_addr;
                cdb_rob_addr                <= alu_rs_fu_stage_reg.rob_addr;
            end
        end
    end

endmodule
