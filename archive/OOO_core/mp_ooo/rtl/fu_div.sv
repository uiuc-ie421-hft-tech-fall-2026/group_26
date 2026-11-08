// /*
//     MODULE DESCRIPTION

//     DIV Module

// */

module fu_div
import rv32im_types::*;
import params::*;
(
    input logic clk,
    input logic rst,

    input rs_fu_stage_reg_t muldiv_rs_fu_stage_reg,

    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    input logic [BR_MASK_LEN-1:0] mask_clear,

    output monitor_struct_t           cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr,

    // Check if fu_mul is committing this cycle
    input  logic mul_commit,

    // RS/issue must check this before dispatching a div
    output logic busy,

    input logic bypass,

    output logic [BR_MASK_LEN-1:0]    div_br_mask
);

    //Stage Register Assigns
    logic [31:0] a, b;
    logic [2:0]  fu_op;
    logic        fu_out_sel;

    assign a          = muldiv_rs_fu_stage_reg.a;
    assign b          = muldiv_rs_fu_stage_reg.b;
    assign fu_op      = muldiv_rs_fu_stage_reg.fu_op;
    assign fu_out_sel = muldiv_rs_fu_stage_reg.fu_out_sel;

    // sign extension
    logic sign;
    assign sign = (fu_op == muldiv_op_div) | (fu_op == muldiv_op_rem);

    logic [32:0] a_in, b_in;
    assign a_in = sign ? {a[31], a} : {1'b0, a};
    assign b_in = sign ? {b[31], b} : {1'b0, b};

    // ── DW_div_seq interface signals ──
    logic        start, complete, div_by_0;
    logic [32:0] quotient, remainder;

    // ── held metadata for the in-flight operation ──
    monitor_struct_t              held_rvfi;
    logic [PRF_DEPTH_LOG2-1:0]    held_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0]      held_rob_addr;
    logic [BR_MASK_LEN-1:0]       held_br_mask;
    logic                         held_rem_vs_div;
    logic                         held_valid;   // not flushed
    logic                         busy_reg;

    // ── control ──
    logic new_valid_div;
    assign new_valid_div = !bypass & fu_out_sel & muldiv_rs_fu_stage_reg.rvfi_stuff.commit;

    // start only when divider is idle
    assign start = new_valid_div & !busy_reg;
    assign busy  = busy_reg;

    // flush check for held operation
    logic held_flushed;
    assign held_flushed = flush & held_br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]];

    // flush check for incoming operation
    logic incoming_flushed;
    assign incoming_flushed = flush & muldiv_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]];

    always_ff @(posedge clk) begin
        if (rst) begin
            held_rvfi       <= '0;
            held_rd_p_addr  <= '0;
            held_rob_addr   <= '0;
            held_br_mask    <= '0;
            held_rem_vs_div <= '0;
            held_valid      <= '0;
            busy_reg        <= '0;
        end else begin
            // ── divider finished ──
            if (complete & !mul_commit) begin
                busy_reg <= 1'b0;
                held_rvfi.commit <= '0;
                held_rob_addr <= '0;
                held_rd_p_addr <= '0;
            end

            // ── flush always wins ──
            if (held_flushed) begin
                held_valid <= 1'b0;
                // busy_reg stays 1 — HW must finish (early_start=0)
                // result will be discarded when complete fires
            end

            // ── launch new division ──
            if (start & !incoming_flushed) begin
                held_rvfi       <= muldiv_rs_fu_stage_reg.rvfi_stuff; 
                held_rd_p_addr  <= muldiv_rs_fu_stage_reg.rd_p_addr;
                held_rob_addr   <= muldiv_rs_fu_stage_reg.rob_addr;
                held_br_mask    <= muldiv_rs_fu_stage_reg.br_mask & mask_clear;
                held_rem_vs_div <= fu_op[1];
                held_valid      <= 1'b1;
                busy_reg        <= 1'b1;
            end else begin
                // keep br_mask current every cycle
                held_br_mask <= held_br_mask & mask_clear;
            end
        end
    end

    // ── CDB output: valid only on complete with non-flushed op ──
    always_comb begin
        cdb_rvfi_stuff = held_rvfi;
        if (div_by_0) begin
            cdb_rvfi_stuff.rd_data = held_rem_vs_div ? held_rvfi.rs1_data : '1;
        end else begin
            cdb_rvfi_stuff.rd_data = held_rem_vs_div ? remainder[31:0] : quotient[31:0];
        end
        cdb_rvfi_stuff.commit = '0;
        cdb_rob_addr  = held_rob_addr;
        cdb_rd_p_addr = held_rd_p_addr;

        if (complete & held_valid & !mul_commit) begin
            cdb_rvfi_stuff.commit = held_rvfi.commit;
        end

        div_br_mask = held_br_mask;
    end

    // ── sequential divider ──
    DW_div_seq #(
        .a_width     (33),
        .b_width     (33),
        .tc_mode     (1),
        .num_cyc     (DIV_STAGES_NUM),
        .rst_mode    (1),          // sync reset
        .input_mode  (1),          // inputs latched on start
        .output_mode (1),          // outputs held after complete
        .early_start (0)
    ) div_inst (
        .clk         (clk),
        .rst_n       (~rst),
        .hold        (1'b0),
        .start       (start),
        .a           (a_in),
        .b           (b_in),
        .complete    (complete),
        .divide_by_0 (div_by_0),
        .quotient    (quotient),
        .remainder   (remainder)
    );

endmodule
