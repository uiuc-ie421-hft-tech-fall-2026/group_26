/*
    MODULE DESCRIPTION

    Reservation Station Module

    INTERFACE REQUIREMENTS:
    - CDB ADDR NEEDS TO BE 0 WHEN NOT SENDING

*/

module rs 
import params::*;
import rv32im_types::*;
#(
    parameter RS_DEPTH_LOG2 = 2,
    parameter FU_NUM = 1
)(
    input logic clk,
    input logic rst,

    // From Dispatch
    input logic rs_sel,

    // From CDB
    input logic [PRF_DEPTH_LOG2-1:0] rd_p_addr[CDB_NUM],
    input logic rd_p_v[CDB_NUM],
    
    // To Physical Register File
    output logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr,
    output logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr,

    // Backpressure
    output logic rs_fu_bp,
    
    // To Functional Unit
    input logic fu_ready[FU_NUM],
    output logic fu_sel[FU_NUM],

    // Stage Reg
    input dp_res_stage_reg_t dp_res_stage_reg,
    output rs_fu_stage_reg_t rs_fu_stage_reg_n
);

    localparam RS_SIZE = 1 << RS_DEPTH_LOG2;
    
    dp_res_stage_reg_t rs_entries [RS_SIZE];    //Reservation Entries
    logic rs_valid [RS_SIZE];                   //Reservation validness
    
    logic [RS_DEPTH_LOG2-1 : 0] rs_entry_sel, rs_evict_sel;
    logic full, available;
    logic fu_full;

    logic inst_valid;

    assign rs_fu_bp = full;

    //Insertion
    always_ff @ (posedge clk) begin
        if (rst) begin 
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                rs_entries[i] <= '0;
                rs_valid[i] <= '0;
            end
        end else begin
            if (rs_sel && !full) begin
                rs_entries[rs_entry_sel] <= dp_res_stage_reg;
                rs_valid[rs_entry_sel] <= inst_valid;
            end
            if (available & !fu_full) begin
                rs_valid[rs_evict_sel] <= '0;
            end
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                for (integer unsigned j = 0; j < CDB_NUM; j++) begin
                    if (rd_p_addr[j] ==  rs_entries[i].rs1_p_addr) begin
                        rs_entries[i].rs1_v <= '1;
                    end
                    if (rd_p_addr[j] ==  rs_entries[i].rs2_p_addr) begin
                        rs_entries[i].rs2_v <= '1;
                    end

                end
            end
        end
    end

    //RS Entry Instruction
    always_comb begin
        rs_entry_sel = '0;
        full = '1;
        for (integer unsigned i = 0; i < RS_SIZE; i++) begin
            if (!rs_valid[i]) begin
                full = '0;
                rs_entry_sel = RS_DEPTH_LOG2'(i);
            end 
        end
    end

    //RS Evict Instruction
    always_comb begin
        rs_evict_sel = '0;
        available = '0;
        for (integer unsigned i = 0; i < RS_SIZE; i++) begin
            if (rs_valid[i] && rs_entries[i].rs1_v && rs_entries[i].rs2_v) begin
                available = '1;
                rs_evict_sel = RS_DEPTH_LOG2'(i);
            end 
        end
    end

    //Sending to WHICH FU
    always_comb begin
        fu_full = '1;
        for (integer unsigned i = 0; i < FU_NUM; i++) begin
            fu_sel[i] = '0;
        end
        for (integer unsigned i = 0; i < FU_NUM; i++) begin
            if (fu_ready[i]) begin
                fu_full = '0;
                fu_sel[i] = '1;
                break;
            end
        end
    end

    always_comb begin
        rs1_p_addr = rs_entries[rs_evict_sel].rs1_p_addr;
        rs2_p_addr = rs_entries[rs_evict_sel].rs2_p_addr;
    end

    //Stage Registers
    always_comb begin
        rs_fu_stage_reg_n.rvfi_stuff    =  rs_entries[rs_evict_sel].rvfi_stuff  ;
        rs_fu_stage_reg_n.fu_op         =  rs_entries[rs_evict_sel].fu_op       ;
        rs_fu_stage_reg_n.fu_out_sel    =  rs_entries[rs_evict_sel].fu_out_sel  ;
        rs_fu_stage_reg_n.fu_in1        =  rs_entries[rs_evict_sel].fu_in1      ;
        rs_fu_stage_reg_n.fu_in2        =  rs_entries[rs_evict_sel].fu_in2      ;
        rs_fu_stage_reg_n.imm           =  rs_entries[rs_evict_sel].imm         ;
        rs_fu_stage_reg_n.rd_p_addr     =  rs_entries[rs_evict_sel].rd_p_addr   ;
        rs_fu_stage_reg_n.rob_addr      =  rs_entries[rs_evict_sel].rob_addr    ;
    
    end

    //Aliases
    always_comb begin
        inst_valid  = dp_res_stage_reg.rvfi_stuff.commit;
    end
        

endmodule   