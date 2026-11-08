module fu_br_s2
import params::*;
import rv32im_types::*;
(
    input logic clk,
    input logic rst,

    input  rs_fu_stage_reg_t              br_rs_fu_stage_reg,

    output logic                           br_res,
    output logic                           flush,
    output logic [$clog2(BR_MASK_LEN):0]  flush_addr,
    output logic [BR_MASK_LEN-1:0]        flush_mask,
    output logic [31:0]                   fu_out,
    output logic [31:0]                   br_target,
    output logic [63:0]                   ord_target,
    output logic                           cdb_is_br,
    output logic                           cdb_is_jalr,

    // Broadcasting Logic
    output monitor_struct_t               cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0]     cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0]       cdb_rob_addr,


    // Gshare Update
    output logic [1:0]                    cdb_pht_counter,
    output logic [PHT_DEPTH_LOG2-1:0]     cdb_pht_index
);

    // =========================================================================
    // Combinational compute — directly from registered RS output
    // =========================================================================
    logic        inst_valid;
    logic [2:0]  fu_op;
    logic [31:0] a, b;
    logic [31:0] rs1_data, rs2_data;
    logic        prediction;
    logic        cmp;
    logic [31:0] br_dst;

    assign fu_op      = br_rs_fu_stage_reg.fu_op;
    assign a          = br_rs_fu_stage_reg.a;
    assign b          = br_rs_fu_stage_reg.b;
    assign rs1_data   = br_rs_fu_stage_reg.rvfi_stuff.rs1_data;
    assign rs2_data   = br_rs_fu_stage_reg.rvfi_stuff.rs2_data;
    assign prediction = br_rs_fu_stage_reg.prediction;

    // *** THE FIX: check own registered flush output against incoming instruction ***
    assign inst_valid = br_rs_fu_stage_reg.rvfi_stuff.commit
                      & !(flush & br_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]);

    always_comb begin
        unique case (fu_op)
            br_op_beq : cmp = (rs1_data == rs2_data);
            br_op_bne : cmp = (rs1_data != rs2_data);
            br_op_blt : cmp = (signed'(rs1_data) <  signed'(rs2_data));
            br_op_bge : cmp = (signed'(rs1_data) >= signed'(rs2_data));
            br_op_bltu: cmp = (rs1_data <  rs2_data);
            br_op_bgeu: cmp = (rs1_data >= rs2_data);
            default   : cmp = '0;
        endcase
    end

    logic is_branch, is_jalr, not_jal;
    logic flush_branch, flush_jalr;

    assign is_jalr      = (fu_op == br_op_jalr);
    assign not_jal      = (fu_op != br_op_jal);
    assign is_branch    = not_jal & !is_jalr;
    
    logic flush_if_taken, flush_if_not_taken;
    assign flush_if_taken     = (!prediction) & is_branch;  // cmp=1, prediction=0 → flush
    assign flush_if_not_taken = ( prediction) & is_branch;  // cmp=0, prediction=1 → flush

    assign flush_branch = cmp ? flush_if_taken : flush_if_not_taken;
    assign flush_jalr   = ((prediction & (br_dst != br_rs_fu_stage_reg.prediction_target)) | (prediction == '0)) & is_jalr;

    always_comb begin
        br_dst      = a + b;
        br_dst[1:0] = '0;
    end

    // =========================================================================
    // Output register — only stage in this FU
    // =========================================================================
    always_ff @(posedge clk) begin
        if (rst) begin
            br_res        <= '0;
            flush         <= '0;
            flush_addr    <= '0;
            flush_mask    <= '0;
            fu_out        <= '0;
            br_target     <= '0;
            ord_target    <= '0;
            cdb_is_br     <= '0;
            cdb_is_jalr   <= '0;

            cdb_rvfi_stuff  <= '0;
            cdb_rd_p_addr   <= '0;
            cdb_rob_addr    <= '0;


            cdb_pht_counter <= '0;
            cdb_pht_index   <= '0;
        end else begin
            cdb_rvfi_stuff.commit   <= inst_valid;
            flush                   <= (flush_branch | flush_jalr) & inst_valid;
            if(inst_valid)begin
                flush_addr              <= br_rs_fu_stage_reg.mask_addr;
                flush_mask              <= br_rs_fu_stage_reg.br_mask;
                br_res                  <= !(is_branch & (cmp == '0));
                fu_out                  <= br_rs_fu_stage_reg.rvfi_stuff.pc_next;
                br_target               <= !(is_branch & (cmp == '0)) ? br_dst : br_rs_fu_stage_reg.rvfi_stuff.pc_next;
                ord_target              <= br_rs_fu_stage_reg.rvfi_stuff.order;
                
                cdb_is_br               <= is_branch ;
                cdb_is_jalr             <= is_jalr   ;
                cdb_rvfi_stuff          <= br_rs_fu_stage_reg.rvfi_stuff;
                cdb_rd_p_addr           <= br_rs_fu_stage_reg.rd_p_addr;
                cdb_rob_addr            <= br_rs_fu_stage_reg.rob_addr;
                cdb_pht_counter         <= br_rs_fu_stage_reg.pht_counter;
                cdb_pht_index           <= br_rs_fu_stage_reg.pht_index;
            end

        end
    end

endmodule

