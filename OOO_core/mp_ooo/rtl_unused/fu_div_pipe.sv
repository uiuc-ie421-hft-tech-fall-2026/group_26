// /*
//     MODULE DESCRIPTION

//     DIV Module

// */

module fu_div_pipe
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

    //CDB stuff
    output monitor_struct_t           cdb_rvfi_stuff,
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr,
    output logic [ROB_DEPTH_LOG2:0] cdb_rob_addr,
    output logic [BR_MASK_LEN-1:0] cdb_br_mask
);

    //Stage register assigns
    logic [31:0]  a, b;
    logic [2:0]   fu_op;
    logic         fu_out_sel;     //MUL == 0, DIV == 1
    
    monitor_struct_t rs_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] rs_rd_p_addr;        
    logic [ROB_DEPTH_LOG2:0] rs_rob_addr;

    logic [32:0] a_in, b_in;
    logic [32:0] quotient; 
    logic [32:0] remainder;
    logic div_by_0;
    logic sign;    

    assign a = muldiv_rs_fu_stage_reg.a;
    assign b = muldiv_rs_fu_stage_reg.b;
    assign fu_op = muldiv_rs_fu_stage_reg.fu_op;
    assign fu_out_sel = muldiv_rs_fu_stage_reg.fu_out_sel;
    assign rs_rd_p_addr = muldiv_rs_fu_stage_reg.rd_p_addr;
    assign rs_rob_addr = muldiv_rs_fu_stage_reg.rob_addr;
    assign rs_rvfi_stuff = muldiv_rs_fu_stage_reg.rvfi_stuff;

    assign sign = (fu_op == muldiv_op_div) | (fu_op == muldiv_op_rem);
    assign a_in = sign ? {a[31], a} : {1'b0, a};
    assign b_in = sign ? {b[31], b} : {1'b0, b};

    logic rem_vs_div_0_next;
    logic rem_vs_div [DIV_STAGES_NUM];           //Rem = 1, div  = 0
    assign rem_vs_div_0_next = fu_op[1];

    monitor_struct_t rvfi_stuff_0_next, rvfi_stuff_last_next;
    monitor_struct_t rvfi_stuff [DIV_STAGES_NUM];
    logic [PRF_DEPTH_LOG2-1:0] rd_p_addr[DIV_STAGES_NUM];
    logic [ROB_DEPTH_LOG2:0] rob_addr [DIV_STAGES_NUM];
    logic [BR_MASK_LEN-1:0] br_mask[DIV_STAGES_NUM];

    assign cdb_rvfi_stuff   =  rvfi_stuff[DIV_STAGES_NUM-1];
    assign cdb_rd_p_addr    =  rd_p_addr [DIV_STAGES_NUM-1];
    assign cdb_rob_addr     =  rob_addr  [DIV_STAGES_NUM-1];
    assign cdb_br_mask      =  br_mask   [MUL_STAGES_NUM-1];

    always_ff @ (posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 0; i < DIV_STAGES_NUM; i++) begin
                rvfi_stuff [i] <= '0;
                rd_p_addr  [i] <= '0;
                rob_addr   [i] <= '0;
                rem_vs_div [i] <= '0;
                br_mask    [i] <= '0;
            end
        end else begin
            rvfi_stuff[0] <= rvfi_stuff_0_next;
            rd_p_addr[0] <= rs_rd_p_addr;
            rob_addr[0] <= rs_rob_addr;
            rem_vs_div[0] <= rem_vs_div_0_next;
            br_mask[0] <= muldiv_rs_fu_stage_reg.br_mask & mask_clear;

            for (integer unsigned i = 1; i < $unsigned(DIV_STAGES_NUM-1); i++) begin
                rvfi_stuff[i] <= rvfi_stuff[i-1];
                rd_p_addr[i]  <= rd_p_addr[i-1] ;
                rob_addr[i]   <= rob_addr[i-1]  ; 
                rem_vs_div[i] <= rem_vs_div[i-1];
                br_mask[i]     <= br_mask[i-1] & mask_clear; 
            end

            rvfi_stuff[DIV_STAGES_NUM-1] <= rvfi_stuff_last_next;
            rd_p_addr[DIV_STAGES_NUM-1]  <= rvfi_stuff[DIV_STAGES_NUM-2].commit & !(flush && br_mask[DIV_STAGES_NUM-2][flush_addr[$clog2(BR_MASK_LEN)-1:0]]) ? rd_p_addr[DIV_STAGES_NUM-2] : '0;
            rob_addr[DIV_STAGES_NUM-1]   <= rvfi_stuff[DIV_STAGES_NUM-2].commit & !(flush && br_mask[DIV_STAGES_NUM-2][flush_addr[$clog2(BR_MASK_LEN)-1:0]]) ? rob_addr[DIV_STAGES_NUM-2] : '0;
            rem_vs_div[DIV_STAGES_NUM-1] <= rem_vs_div[DIV_STAGES_NUM-2];
            br_mask[DIV_STAGES_NUM-1]    <= br_mask[DIV_STAGES_NUM-2] & mask_clear; 

            //Flushing logic, always takes priority
            //If the branch mask at flush_addr is 1, then set commit to 0
            if (flush) begin
                if (muldiv_rs_fu_stage_reg.br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                    rvfi_stuff[0].commit <= '0;
                end
                for (integer unsigned i = 1; i < DIV_STAGES_NUM; i++) begin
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
        rvfi_stuff_0_next.commit = fu_out_sel & rs_rvfi_stuff.commit;
        rvfi_stuff_last_next = rvfi_stuff[DIV_STAGES_NUM-2];
        if (div_by_0) begin
            rvfi_stuff_last_next.rd_data = rem_vs_div[DIV_STAGES_NUM-2] ? rvfi_stuff[DIV_STAGES_NUM-2].rs1_data : '1;                                      
        end else begin
            rvfi_stuff_last_next.rd_data = rem_vs_div[DIV_STAGES_NUM-2] ? remainder[31:0] : quotient[31:0];
        end
    end

    DW_div_pipe #(
    .a_width    (33),
    .b_width    (33),
    .tc_mode    (1),            // Signed (controlled by input sign extension)
    .rem_mode   (1),
    .num_stages (DIV_STAGES_NUM),
    .stall_mode (0),
    .rst_mode   (1),
    .op_iso_mode(0)
    ) div_inst (
        .clk        (clk),
        .rst_n      (~rst),
        .en         (1'b1),
        .a          (a_in),
        .b          (b_in),
        .quotient   (quotient),
        .remainder  (remainder),
        .divide_by_0(div_by_0)      
    );

endmodule

