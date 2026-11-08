// /*
//     MODULE DESCRIPTION

//     MUL Module

// */

/*
    MODULE DESCRIPTION

    MUL Module
    Stage 0: registers RS inputs to shorten critical path into mul_pipe.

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

    input logic bypass,

    output logic [BR_MASK_LEN-1:0]    mul_br_mask

);

    // --------------------------------------------------------------
    // Combinational a_in / b_in mux from RS inputs
    // --------------------------------------------------------------
    logic [32:0] a_in_next;
    logic [32:0] b_in_next;

    always_comb begin
        case (muldiv_rs_fu_stage_reg.fu_op)
            3'b001:  begin a_in_next = {muldiv_rs_fu_stage_reg.a[31], muldiv_rs_fu_stage_reg.a}; b_in_next = {muldiv_rs_fu_stage_reg.b[31], muldiv_rs_fu_stage_reg.b}; end  // mulh
            3'b010:  begin a_in_next = {muldiv_rs_fu_stage_reg.a[31], muldiv_rs_fu_stage_reg.a}; b_in_next = {1'b0,  muldiv_rs_fu_stage_reg.b}; end  // mulhsu
            3'b011:  begin a_in_next = {1'b0,  muldiv_rs_fu_stage_reg.a}; b_in_next = {1'b0,  muldiv_rs_fu_stage_reg.b}; end  // mulhu
            default: begin a_in_next = {1'b0,  muldiv_rs_fu_stage_reg.a}; b_in_next = {1'b0,  muldiv_rs_fu_stage_reg.b}; end  // mul
        endcase
    end

    // --------------------------------------------------------------
    // Stage 0: register RS inputs (mirrors fu_alu stage1)
    // --------------------------------------------------------------
    logic [32:0]               stage0_a_in;
    logic [32:0]               stage0_b_in;
    logic                      stage0_low_vs_high;
    monitor_struct_t           stage0_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] stage0_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0]   stage0_rob_addr;
    logic [BR_MASK_LEN-1:0]    stage0_br_mask;

    always_ff @ (posedge clk) begin
        if (rst) begin
            stage0_a_in        <= '0;
            stage0_b_in        <= '0;
            stage0_low_vs_high <= '0;
            stage0_rvfi_stuff  <= '0;
            stage0_rd_p_addr   <= '0;
            stage0_rob_addr    <= '0;
            stage0_br_mask     <= '0;
        end else begin
            // Always advance valid + br_mask
            stage0_rvfi_stuff.commit <= !bypass & !muldiv_rs_fu_stage_reg.fu_out_sel
                                        & muldiv_rs_fu_stage_reg.rvfi_stuff.commit
                                        & !(flush & muldiv_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]);
            stage0_br_mask <= muldiv_rs_fu_stage_reg.br_mask & mask_clear;

            // Gate payload on valid incoming entry, also not Bypass
            if (!bypass & muldiv_rs_fu_stage_reg.rvfi_stuff.commit
                & !muldiv_rs_fu_stage_reg.fu_out_sel
                & !(flush & muldiv_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]])) begin
                stage0_a_in        <= a_in_next;
                stage0_b_in        <= b_in_next;
                stage0_low_vs_high <= (muldiv_rs_fu_stage_reg.fu_op == mul_f3_mul);
                stage0_rd_p_addr   <= muldiv_rs_fu_stage_reg.rd_p_addr;
                stage0_rob_addr    <= muldiv_rs_fu_stage_reg.rob_addr;
                stage0_rvfi_stuff  <= muldiv_rs_fu_stage_reg.rvfi_stuff;
                // commit gets overwritten above (last-write wins), which is correct
            end
        end
    end

    // --------------------------------------------------------------
    // Metadata pipeline matching mul_pipe latency
    // --------------------------------------------------------------
    logic [65:0] mul_result;

    monitor_struct_t           rvfi_stuff  [MUL_STAGES_NUM];
    logic [PRF_DEPTH_LOG2-1:0] rd_p_addr   [MUL_STAGES_NUM];
    logic [ROB_DEPTH_LOG2:0]   rob_addr    [MUL_STAGES_NUM];
    logic                      low_vs_high [MUL_STAGES_NUM];
    logic [BR_MASK_LEN-1:0]    br_mask     [MUL_STAGES_NUM];

    assign cdb_rvfi_stuff = rvfi_stuff[MUL_STAGES_NUM-1];
    assign cdb_rd_p_addr  = rd_p_addr [MUL_STAGES_NUM-1];
    assign cdb_rob_addr   = rob_addr  [MUL_STAGES_NUM-1];

    monitor_struct_t rvfi_stuff_last_next;

    always_comb begin
        rvfi_stuff_last_next = rvfi_stuff[MUL_STAGES_NUM-2];
        // mul_result[31:0]  = low 32 bits of true 64-bit product
        // mul_result[63:32] = high 32 bits of true 64-bit product
        // (bits [65:64] are just sign extension of the 66-bit result, discard)
        rvfi_stuff_last_next.rd_data = low_vs_high[MUL_STAGES_NUM-2] ? mul_result[31:0] : mul_result[63:32];
    end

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
            // --- Stage 0 ---
            rvfi_stuff[0].commit <= stage0_rvfi_stuff.commit;
            br_mask[0]           <= stage0_br_mask & mask_clear;
            if (stage0_rvfi_stuff.commit) begin
                rvfi_stuff[0]  <= stage0_rvfi_stuff;   // last-write on .commit is same value
                rd_p_addr[0]   <= stage0_rd_p_addr;
                rob_addr[0]    <= stage0_rob_addr;
                low_vs_high[0] <= stage0_low_vs_high;
            end

            // --- Middle stages ---
            for (integer unsigned i = 1; i < $unsigned(MUL_STAGES_NUM-1); i++) begin
                rvfi_stuff[i].commit <= rvfi_stuff[i-1].commit;
                br_mask[i]           <= br_mask[i-1] & mask_clear;
                if (rvfi_stuff[i-1].commit) begin
                    rvfi_stuff[i]  <= rvfi_stuff[i-1];
                    rd_p_addr[i]   <= rd_p_addr[i-1];
                    rob_addr[i]    <= rob_addr[i-1];
                    low_vs_high[i] <= low_vs_high[i-1];
                end
            end

            // --- Last stage (merges mul result into rvfi_stuff) ---
            rvfi_stuff[MUL_STAGES_NUM-1].commit <= rvfi_stuff_last_next.commit;
            br_mask[MUL_STAGES_NUM-1]           <= br_mask[MUL_STAGES_NUM-2] & mask_clear;
            if (rvfi_stuff[MUL_STAGES_NUM-2].commit) begin
                rvfi_stuff[MUL_STAGES_NUM-1]  <= rvfi_stuff_last_next;
                rd_p_addr[MUL_STAGES_NUM-1]   <= rd_p_addr[MUL_STAGES_NUM-2];
                rob_addr[MUL_STAGES_NUM-1]    <= rob_addr[MUL_STAGES_NUM-2];
                low_vs_high[MUL_STAGES_NUM-1] <= low_vs_high[MUL_STAGES_NUM-2];
            end

            // --- Flush (always takes priority via last-write-wins) ---
            if (flush) begin
                if (stage0_br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]])
                    rvfi_stuff[0].commit <= '0;
                for (integer unsigned i = 1; i < MUL_STAGES_NUM; i++) begin
                    if (br_mask[i-1][flush_addr[$clog2(BR_MASK_LEN)-1:0]])
                        rvfi_stuff[i].commit <= '0;
                end
            end
        end
    end

    assign mul_br_mask = br_mask[MUL_STAGES_NUM-1];

    // Always TC=1 — sign information is encoded in the 33th bit of a and b
    mul_pipe #(
        .A_WIDTH(33),
        .B_WIDTH(33),
        .STAGES(MUL_STAGES_NUM)
    ) mul_inst (
        .clk(clk),
        .a(stage0_a_in),
        .b(stage0_b_in),
        .out(mul_result)
    );

endmodule

