/*
    MODULE DESCRIPTION

    Old MUL Module

*/

module fu_mul
import rv32im_types::*;
import params::*;
(
    input logic clk,
    input logic rst,

    input rs_fu_stage_reg_t muldiv_rs_fu_stage_reg,

    //Flushing logic
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    //Commit logic
    input logic [BR_MASK_LEN-1:0] mask_clear,

    output monitor_struct_t           cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr,
    output logic [BR_MASK_LEN-1:0] cdb_br_mask
);
    
    //Stage Register Assigns
    logic [2:0]   fu_op;
    logic         fu_out_sel;     //MUL == 0, DIV == 1
    logic [31:0]  a, b;
    
    monitor_struct_t rs_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] rs_rd_p_addr;        
    logic [ROB_DEPTH_LOG2:0]   rs_rob_addr;

    assign fu_op = muldiv_rs_fu_stage_reg.fu_op;
    assign fu_out_sel = muldiv_rs_fu_stage_reg.fu_out_sel;
    assign a = muldiv_rs_fu_stage_reg.a;
    assign b = muldiv_rs_fu_stage_reg.b;

    assign rs_rvfi_stuff = muldiv_rs_fu_stage_reg.rvfi_stuff;
    assign rs_rd_p_addr = muldiv_rs_fu_stage_reg.rd_p_addr;
    assign rs_rob_addr = muldiv_rs_fu_stage_reg.rob_addr;



    logic [32:0] a_in;
    logic [32:0] b_in;
    logic [65:0] mul_result;    
    logic sign;      

    always_comb begin
        case (fu_op)
            3'b001:  begin a_in = {a[31], a}; b_in = {b[31], b}; end  // mulh
            3'b010:  begin a_in = {a[31], a}; b_in = {1'b0,  b}; end  // mulhsu
            3'b011:  begin a_in = {1'b0,  a}; b_in = {1'b0,  b}; end  // mulhu
            default: begin a_in = {1'b0,  a}; b_in = {1'b0,  b}; end  // mul
        endcase
    end
           
    monitor_struct_t rvfi_stuff_0_next, rvfi_stuff_last_next;
    monitor_struct_t rvfi_stuff [MUL_STAGES_NUM];
    logic [PRF_DEPTH_LOG2-1:0] rd_p_addr[MUL_STAGES_NUM];
    logic [ROB_DEPTH_LOG2:0] rob_addr [MUL_STAGES_NUM];
    logic low_vs_high [MUL_STAGES_NUM];
    logic [BR_MASK_LEN-1:0] br_mask[MUL_STAGES_NUM];

    assign cdb_rvfi_stuff   =  rvfi_stuff[MUL_STAGES_NUM-1];
    assign cdb_rd_p_addr    =  rd_p_addr [MUL_STAGES_NUM-1];
    assign cdb_rob_addr     =  rob_addr  [MUL_STAGES_NUM-1];
    assign cdb_br_mask      =  br_mask   [MUL_STAGES_NUM-1];

    always_ff @ (posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 0; i < MUL_STAGES_NUM; i++) begin
                rvfi_stuff  [i] <= '0;
                rd_p_addr   [i] <= '0;
                rob_addr    [i] <= '0;
                low_vs_high [i] <= '0;
                br_mask     [i] <= '0;
            end
        end else begin
            rvfi_stuff[0] <= rvfi_stuff_0_next;
            rd_p_addr[0] <= rs_rd_p_addr;
            rob_addr[0] <= rs_rob_addr;
            low_vs_high[0] <= (fu_op == mul_f3_mul);
            br_mask[0] <= muldiv_rs_fu_stage_reg.br_mask & mask_clear;

            for (integer unsigned i = 1; i < $unsigned(MUL_STAGES_NUM-1); i++) begin
                rvfi_stuff[i]  <= rvfi_stuff[i-1] ;
                rd_p_addr[i]   <= rd_p_addr[i-1]  ;
                rob_addr[i]    <= rob_addr[i-1]   ; 
                low_vs_high[i] <= low_vs_high[i-1]; 
                br_mask[i]     <= br_mask[i-1]    & mask_clear; 
            end

            rvfi_stuff[MUL_STAGES_NUM-1]  <= rvfi_stuff_last_next;
            rd_p_addr[MUL_STAGES_NUM-1] <= rvfi_stuff[MUL_STAGES_NUM-2].commit & !(flush && br_mask[MUL_STAGES_NUM-2][flush_addr[$clog2(BR_MASK_LEN)-1:0]]) ? rd_p_addr[MUL_STAGES_NUM-2] : '0;
            rob_addr[MUL_STAGES_NUM-1]  <= rvfi_stuff[MUL_STAGES_NUM-2].commit & !(flush && br_mask[MUL_STAGES_NUM-2][flush_addr[$clog2(BR_MASK_LEN)-1:0]]) ? rob_addr[MUL_STAGES_NUM-2] : '0;
            low_vs_high[MUL_STAGES_NUM-1] <= low_vs_high[MUL_STAGES_NUM-2];
            br_mask[MUL_STAGES_NUM-1] <= br_mask[MUL_STAGES_NUM-2] & mask_clear;

            //Flushing logic, always takes priority
            //If the branch mask at flush_addr is 1, then set commit to 0
            if (flush) begin
                if (muldiv_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                    rvfi_stuff[0].commit <= '0;
                end
                for (integer unsigned i = 1; i < MUL_STAGES_NUM; i++) begin
                    if (br_mask[i-1][flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        rvfi_stuff[i].commit <= '0;
                    end
                end
            end
        end
    end

    //The input is only valid if the reservation station select is correct
    always_comb begin
        rvfi_stuff_0_next = rs_rvfi_stuff;
        rvfi_stuff_0_next.commit = !fu_out_sel & rs_rvfi_stuff.commit;
        rvfi_stuff_last_next = rvfi_stuff[MUL_STAGES_NUM-2];
        // mul_result[31:0]  = low 32 bits of true 64-bit product
        // mul_result[63:32] = high 32 bits of true 64-bit product
        // (bits [65:64] are just sign extension of the 66-bit result, discard)
        rvfi_stuff_last_next.rd_data = low_vs_high [MUL_STAGES_NUM-2] ? mul_result[31:0] : mul_result[63:32];
    end

    assign sign = fu_op[1];     //Tells multiply either signed or unsigned

    // Always TC=1 — sign information is encoded in the 33th bit of a and b
    generate
        if      (MUL_STAGES_NUM == 2) begin
            DW02_mult_2_stage #(33, 33) U1 (.A(a_in), .B(b_in), .TC(1'b1), .CLK(clk), .PRODUCT(mul_result));
        end
        else if (MUL_STAGES_NUM == 3) begin
            DW02_mult_3_stage #(33, 33) U1 (.A(a_in), .B(b_in), .TC(1'b1), .CLK(clk), .PRODUCT(mul_result));
        end
        else if (MUL_STAGES_NUM == 4) begin
            DW02_mult_4_stage #(33, 33) U1 (.A(a_in), .B(b_in), .TC(1'b1), .CLK(clk), .PRODUCT(mul_result));
        end
        else if (MUL_STAGES_NUM == 5) begin
            DW02_mult_5_stage #(33, 33) U1 (.A(a_in), .B(b_in), .TC(1'b1), .CLK(clk), .PRODUCT(mul_result));
        end
        else if (MUL_STAGES_NUM == 6) begin
            DW02_mult_6_stage #(33, 33) U1 (.A(a_in), .B(b_in), .TC(1'b1), .CLK(clk), .PRODUCT(mul_result));
        end
    endgenerate

endmodule