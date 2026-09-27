module fu_br
import params::*;
import rv32im_types::*;
#(
    
)(
    input logic clk,
    input logic rst,
    
    input rs_fu_stage_reg_t br_rs_fu_stage_reg,

    
    output logic br_res,
    output logic flush,
    output logic [$clog2(BR_MASK_LEN):0] flush_addr,
    output logic [BR_MASK_LEN-1:0] flush_mask,
    output logic [31:0] fu_out, 
    output logic [31:0] br_target,
    output logic [63:0] ord_target,
    output logic cdb_is_br,
    output logic cdb_is_jalr,

    // Broadcasting Logic
    output monitor_struct_t           cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr,
    output logic [BR_MASK_LEN-1:0]    cdb_br_mask,

    //Gshare Update
    output logic [1:0]                cdb_pht_counter,
    output logic [PHT_DEPTH_LOG2-1:0] cdb_pht_index
);

    // ── Stage 1: registered input ──
    rs_fu_stage_reg_t stage1_reg;

    always_ff @(posedge clk) begin
        if (rst) begin
            stage1_reg <= '0;
        end else begin
            stage1_reg <= br_rs_fu_stage_reg;
            if (flush) begin
                if (br_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                    stage1_reg.rvfi_stuff.commit <= '0;
                end
            end
        end
    end

    // ── Stage 2: compute from registered inputs ──
    logic inst_valid;
    logic [2:0]   fu_op;
    logic [31:0]  a, b;
    logic [31:0]  rs1_data, rs2_data;
    logic prediction;
    logic cmp;

    logic [1:0]                pht_counter;
    logic [PHT_DEPTH_LOG2-1:0] pht_index;

    assign inst_valid = stage1_reg.rvfi_stuff.commit & !(flush & stage1_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]);
    assign fu_op = stage1_reg.fu_op;
    assign a = stage1_reg.a;
    assign b = stage1_reg.b;
    assign rs1_data = stage1_reg.rvfi_stuff.rs1_data;
    assign rs2_data = stage1_reg.rvfi_stuff.rs2_data;
    assign prediction = stage1_reg.prediction;
    assign pht_counter = stage1_reg.pht_counter;
    assign pht_index = stage1_reg.pht_index;

    //Registered outputs
    logic br_res_r;
    logic flush_r;
    logic [$clog2(BR_MASK_LEN):0] flush_addr_r;
    logic [BR_MASK_LEN-1:0] flush_mask_r;
    logic [31:0] fu_out_r;
    logic [31:0] br_target_r;
    logic [63:0] ord_target_r;
    logic cdb_is_br_r;
    logic cdb_is_jalr_r;

    logic [31:0] br_dst;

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

    logic is_branch, flush_branch;
    logic is_jalr, flush_jalr;
    logic not_jal;

    assign is_jalr = (fu_op == br_op_jalr);
    assign not_jal = (fu_op != br_op_jal);
    assign is_branch = not_jal & !is_jalr;
    assign flush_branch = (prediction != cmp) & is_branch;
    assign flush_jalr =  ((prediction & (br_dst != stage1_reg.prediction_target)) | (prediction == '0)) & is_jalr;

    always_comb begin
        br_dst = a + b;
        br_dst[1:0] = '0;
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            br_res_r      <= '0;
            flush_r       <= '0;
            flush_addr_r  <= '0;
            flush_mask_r  <= '0;
            fu_out_r      <= '0;
            br_target_r   <= '0;
            ord_target_r  <= '0;
            cdb_is_br_r   <= '0;
            cdb_is_jalr_r <= '0;

            cdb_rvfi_stuff  <= '0;
            cdb_rd_p_addr   <= '0;
            cdb_rob_addr    <= '0;
            cdb_br_mask     <= '0;

            cdb_pht_counter  <= '0;
            cdb_pht_index    <= '0;
            
        end else begin
            br_res_r      <= !(is_branch & (cmp == '0));
            flush_r       <= (flush_branch | flush_jalr) & inst_valid;
            flush_addr_r  <= stage1_reg.mask_addr;
            flush_mask_r  <= stage1_reg.br_mask;
            fu_out_r      <= stage1_reg.rvfi_stuff.pc_next;
            br_target_r   <= !(is_branch & (cmp == '0)) ? br_dst : stage1_reg.rvfi_stuff.pc_next;
            ord_target_r  <= stage1_reg.rvfi_stuff.order;
            cdb_is_br_r   <= !is_jalr & not_jal & inst_valid;
            cdb_is_jalr_r <= is_jalr & inst_valid;
            
            cdb_rvfi_stuff          <= stage1_reg.rvfi_stuff;
            cdb_rvfi_stuff.commit   <= inst_valid;
            cdb_rd_p_addr           <= stage1_reg.rd_p_addr;
            cdb_rob_addr            <= stage1_reg.rob_addr;
            cdb_br_mask             <= stage1_reg.br_mask;

            cdb_pht_counter  <= pht_counter;
            cdb_pht_index    <= pht_index;
        end
    end

    //Outputs
    always_comb begin
        br_res = br_res_r;
        flush = flush_r;
        flush_addr = flush_addr_r;
        flush_mask = flush_mask_r;
        fu_out = fu_out_r;
        br_target = br_target_r;
        ord_target = ord_target_r;
        cdb_is_br = cdb_is_br_r;
        cdb_is_jalr = cdb_is_jalr_r;
    end

    logic flush_is_jalr;
    logic flush_is_br;
    always_comb begin
        flush_is_jalr = flush & cdb_is_jalr;
        flush_is_br = flush & cdb_is_br;
    end
    
endmodule
