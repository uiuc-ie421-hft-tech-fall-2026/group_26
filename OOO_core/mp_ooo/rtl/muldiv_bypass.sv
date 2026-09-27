module muldiv_bypass
import params::*;
import rv32im_types::*;
(
    input logic clk, 
    input logic rst,

    // From RS
    input rs_fu_stage_reg_t muldiv_rs_fu_stage_reg,

    // Bypass detection from RS
    input logic bypass, 
    input logic a_bypass_valid,
    input logic b_bypass_valid,
    
    // Flushing logic
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    // Commit logic
    input logic [BR_MASK_LEN-1:0] mask_clear,

    // CDB output
    output monitor_struct_t           cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr,

    // We prioritize muliply, divide, then bypass. If else commit is high, then we hold here
    input logic mul_div_commit,

    output logic bypass_busy,

    output logic [BR_MASK_LEN-1:0]    bypass_br_mask
);

    monitor_struct_t           stage1_rvfi;
    logic [PRF_DEPTH_LOG2-1:0] stage1_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0]   stage1_rob_addr;
    logic [BR_MASK_LEN-1:0]    stage1_br_mask;

    logic stage1_held;
    

    // ── Stage 0: register RS inputs ────────────────────────────────
    logic [31:0]               stage0_a, stage0_b;
    logic [2:0]                stage0_fu_op;
    logic                      stage0_fu_out_sel;
    monitor_struct_t           stage0_rvfi;
    logic [PRF_DEPTH_LOG2-1:0] stage0_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0]   stage0_rob_addr;
    logic [BR_MASK_LEN-1:0]    stage0_br_mask;
    logic                      stage0_a_valid, stage0_b_valid;

    logic [31:0] bypass_result;
    logic stage1_flushed;
    logic stage0_b_neg_one;

    logic incoming_flushed;
    assign incoming_flushed = flush & muldiv_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]];

    logic stage0_flushed;
    assign stage0_flushed = flush & stage0_br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]];

    logic incoming_valid;
    assign incoming_valid = bypass & muldiv_rs_fu_stage_reg.rvfi_stuff.commit & !incoming_flushed;

    assign stage1_held = stage1_rvfi.commit & mul_div_commit;  
    assign bypass_busy =  stage1_rvfi.commit;

    always_ff @(posedge clk) begin
        if (rst) begin
            stage0_a          <= '0;
            stage0_b          <= '0;
            stage0_fu_op      <= '0;
            stage0_fu_out_sel <= '0;
            stage0_rvfi       <= '0;
            stage0_rd_p_addr  <= '0;
            stage0_rob_addr   <= '0;
            stage0_br_mask    <= '0;
            stage0_a_valid    <= '0;
            stage0_b_valid    <= '0;
        end else begin
            if (stage1_held) begin
                // Stage1 can't drain — hold stage0 in place
                stage0_br_mask <= stage0_br_mask & mask_clear;
                if (stage0_flushed) begin
                    stage0_rvfi.commit <= '0;
                end
            end else begin
                // Stage1 free — normal operation
                stage0_rvfi.commit <= incoming_valid;
                stage0_br_mask    <= muldiv_rs_fu_stage_reg.br_mask & mask_clear;

                if (incoming_valid) begin
                    stage0_a          <= muldiv_rs_fu_stage_reg.a;
                    stage0_b          <= muldiv_rs_fu_stage_reg.b;
                    stage0_fu_op      <= muldiv_rs_fu_stage_reg.fu_op;
                    stage0_fu_out_sel <= muldiv_rs_fu_stage_reg.fu_out_sel;
                    stage0_rvfi       <= muldiv_rs_fu_stage_reg.rvfi_stuff;
                    stage0_rd_p_addr  <= muldiv_rs_fu_stage_reg.rd_p_addr;
                    stage0_rob_addr   <= muldiv_rs_fu_stage_reg.rob_addr;
                    stage0_a_valid    <= a_bypass_valid;
                    stage0_b_valid    <= b_bypass_valid;
                end 
            end

            // Flush always wins (last-write-wins)
            if (stage0_flushed) begin
                stage0_rvfi.commit <= '0;
            end
        end
    end

    // ── Combinational result from stage0 registers ─────────────────
    
    assign stage0_b_neg_one = &stage0_b;

    always_comb begin
        bypass_result = '0;

        if (stage0_fu_out_sel) begin // 1 -> divide

            if (stage0_b_valid & ~stage0_b[0]) begin // b == 0, div by zero
                case (stage0_fu_op)
                    muldiv_op_div,
                    muldiv_op_divu : bypass_result = '1;
                    muldiv_op_rem,
                    muldiv_op_remu : bypass_result = stage0_a;
                    default        : bypass_result = '0;
                endcase

            end else if (stage0_a_valid & ~stage0_a[0]) begin // a == 0
                bypass_result = '0;

            end else if (stage0_b_valid & stage0_b[0]) begin // b == 1
                case (stage0_fu_op)
                    muldiv_op_div,
                    muldiv_op_divu : bypass_result = stage0_a;
                    muldiv_op_rem,
                    muldiv_op_remu : bypass_result = '0;
                    default        : bypass_result = '0;
                endcase

            end else if (stage0_a_valid & stage0_a[0]) begin // a == 1, b is unconstrained
                case (stage0_fu_op)
                    muldiv_op_divu : bypass_result = '0;
                    muldiv_op_remu : bypass_result = 32'd1;
                    muldiv_op_div  : bypass_result = stage0_b_neg_one ? 32'hFFFFFFFF : '0;
                    muldiv_op_rem  : bypass_result = stage0_b_neg_one ? '0 : 32'd1;
                    default        : bypass_result = '0;
                endcase
            end

        end else begin // 0 -> multiply

            if ((stage0_a_valid & ~stage0_a[0]) | (stage0_b_valid & ~stage0_b[0])) begin
                bypass_result = '0;

            end else if (stage0_a_valid & stage0_a[0]) begin // a == 1, b unconstrained
                case (stage0_fu_op)
                    3'b000:  bypass_result = stage0_b;
                    3'b001:  bypass_result = {32{stage0_b[31]}};
                    3'b010:  bypass_result = '0;
                    3'b011:  bypass_result = '0;
                    default: bypass_result = '0;
                endcase

            end else if (stage0_b_valid & stage0_b[0]) begin // b == 1, a unconstrained
                case (stage0_fu_op)
                    3'b000:  bypass_result = stage0_a;
                    3'b001:  bypass_result = {32{stage0_a[31]}};
                    3'b010:  bypass_result = {32{stage0_a[31]}};
                    3'b011:  bypass_result = '0;
                    default: bypass_result = '0;
                endcase
            end
        end
    end

    // ── Stage 1: register result, output to CDB ───────────────────
    

    
    assign stage1_flushed = flush & stage1_br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]];

    always_ff @(posedge clk) begin
        if (rst) begin
            stage1_rvfi      <= '0;
            stage1_rd_p_addr <= '0;
            stage1_rob_addr  <= '0;
            stage1_br_mask   <= '0;
        end else begin
            if (stage1_held) begin
                // Suppressed — hold everything, keep mask current
                stage1_br_mask <= stage1_br_mask & mask_clear;
            end else begin
                // Accept from stage0
                stage1_rvfi.commit <= stage0_rvfi.commit & !stage0_flushed;
                stage1_br_mask      <= stage0_br_mask & mask_clear;

                if (stage0_rvfi.commit & !stage0_flushed) begin
                    stage1_rvfi         <= stage0_rvfi;
                    stage1_rvfi.rd_data <= bypass_result;
                    stage1_rd_p_addr    <= stage0_rd_p_addr;
                    stage1_rob_addr     <= stage0_rob_addr;
                end
            end

            // Flush always wins
            if (stage1_flushed) begin
                stage1_rvfi.commit <= '0;
            end
        end
    end

    // ── CDB outputs ───────────────────────────────────────────────
    always_comb begin
        cdb_rvfi_stuff = stage1_rvfi;
        cdb_rvfi_stuff.commit  = stage1_rvfi.commit & !stage1_held; 
        cdb_rd_p_addr  = stage1_rd_p_addr;
        cdb_rob_addr   = stage1_rob_addr;
        bypass_br_mask = stage1_br_mask;
    end
endmodule