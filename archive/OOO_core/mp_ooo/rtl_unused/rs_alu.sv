/*
    MODULE DESCRIPTION

    Reservation Station Module

    INTERFACE REQUIREMENTS:
    - CDB ADDR NEEDS TO BE 0 WHEN NOT SENDING

*/

module rs_alu
import params::*;
import rv32im_types::*;
#(
    parameter RS_DEPTH_LOG2 = RS_ALU_DEPTH_LOG2,
    parameter FU_NUM = FU_ALU_NUM
)(
    input logic clk,
    input logic rst,

    // From Dispatch
    input logic [BACKEND_WIDTH-1:0] rs_sel,

    // From CDB
    input logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr[CDB_NUM],        //Snoop physical address of cdb                             
    
    // To Physical Register File
    output logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr[FU_NUM],
    output logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr[FU_NUM],
    input logic [31:0] prf_rs1_data[FU_NUM], 
    input logic [31:0] prf_rs2_data[FU_NUM],

    // Backpressure
    output logic dp_rs_bp,
    input logic dp_rs_stall,
    
    // To Functional Unit
    // No need for fu_ready or fu_sel in alu since its always active
    // input logic fu_ready[FU_NUM],
    // output logic fu_sel[FU_NUM],

    //Flushing Logic
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    //Committing Mask Logic
    input logic [BR_MASK_LEN-1:0] mask_clear,

    // Stage Reg
    input dp_res_stage_reg_t dp_res_stage_reg[BACKEND_WIDTH],
    output rs_fu_stage_reg_t rs_fu_stage_reg_n[FU_NUM]
);

    localparam RS_SIZE = 1 << RS_DEPTH_LOG2;
    
    dp_res_stage_reg_t rs_entries [RS_SIZE];    //Reservation Entries
    
    //Need to count how many we're actually receiving
    logic [$clog2(BACKEND_WIDTH+1)-1:0] rs_sel_count;
    always_comb begin
        rs_sel_count = '0;
        for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
            rs_sel_count = rs_sel_count + rs_sel[i];
        end
    end

    logic [RS_DEPTH_LOG2-1 : 0] rs_entry_sel[BACKEND_WIDTH];            //Which slots to fill
    logic                       rs_entry_valid [BACKEND_WIDTH];         //Should we actually fill this slot?
    logic [RS_DEPTH_LOG2-1 : 0] rs_evict_sel[FU_NUM];                       //Which entries to send out
    logic                       rs_evict_valid [FU_NUM];                    //Should we actually evict this slot?
    logic [RS_DEPTH_LOG2   : 0] rs_empty_count;                             //How many empty slots we have

    assign dp_rs_bp = rs_empty_count < (RS_DEPTH_LOG2+1)'(rs_sel_count);                        //Stall if we can't accept (note that sel wont be gated by backpressure)

    //Insertion
    always_ff @ (posedge clk) begin
        if (rst) begin 
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                rs_entries[i] <= '0;
            end
        end else begin
            for (integer unsigned f = 0; f < FU_NUM; f++) begin             //Only evict if the eviction is actually valid
                if (rs_evict_valid[f]) begin
                    rs_entries[rs_evict_sel[f]].rvfi_stuff.commit <= '0;
                end
            end
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                for (integer unsigned j = 0; j < CDB_NUM; j++) begin
                    if (cdb_rd_p_addr[j] ==  rs_entries[i].rs1_p_addr & rs_entries[i].rvfi_stuff.commit) begin
                        rs_entries[i].rs1_v <= '1;
                    end
                    if (cdb_rd_p_addr[j] ==  rs_entries[i].rs2_p_addr & rs_entries[i].rvfi_stuff.commit) begin
                        rs_entries[i].rs2_v <= '1;
                    end
                end
            end
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                rs_entries[i].br_mask <= rs_entries[i].br_mask & mask_clear;
            end
            
            //Insert data for each valid insert
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush) begin        //Only insert if its actually valid, and we are not backpressuring
                    rs_entries[rs_entry_sel[s]] <= dp_res_stage_reg[s];
                end
            end
            
            //Flushing logic, always takes priority
            //If the branch mask at flush_addr is 1, then set commit to 0
            if (flush) begin
                for (integer unsigned i = 0; i < RS_SIZE; i++) begin // Flush if
                    if (rs_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        rs_entries[i].rvfi_stuff.commit <= '0;
                    end
                end
            end
        end
    end
    
    

    //RS Entry Instruction
    //Select which empty slots to fill in, and how many slots we have left
    logic rs_entry_claimed [RS_SIZE];
    always_comb begin
        // Track which slots have already been claimed by an earlier lane
        for (integer i = 0; i < RS_SIZE; i++)
            rs_entry_claimed[i] = '0;
        
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            rs_entry_sel[s] = '0;
            rs_entry_valid[s]   = '0;
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if (!rs_entries[i].rvfi_stuff.commit && !rs_entry_claimed[i] && !rs_entry_valid[s] && rs_sel[s]) begin
                    rs_entry_sel[s] = RS_DEPTH_LOG2'(i);
                    rs_entry_claimed[i]     = '1;  // reserve for this lane
                    rs_entry_valid[s]       = '1;  //Acts as a break
                end 
            end
        end

        rs_empty_count = '0;
        for (integer unsigned i = 0; i < RS_SIZE; i++)
            if (!rs_entries[i].rvfi_stuff.commit) rs_empty_count = rs_empty_count + 1'b1;
    end

    //RS Evict Instruction
    //Select which ready instructions to send out, and how many we can send out
    logic rs_entry_evicted [RS_SIZE];
    always_comb begin
        for (integer i = 0; i < RS_SIZE; i++)
            rs_entry_evicted[i] = 1'b0;

        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs_evict_sel[f]   = '0;
            rs_evict_valid[f] = '0;
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if (rs_entries[i].rvfi_stuff.commit && rs_entries[i].rs1_v && rs_entries[i].rs2_v && !rs_entry_evicted[i] && !rs_evict_valid[f]) begin
                    rs_evict_sel[f]   = RS_DEPTH_LOG2'(i);
                    rs_entry_evicted[i] = '1;  
                    rs_evict_valid[f]   = '1;  
                end
            end
        end
    end

    always_comb begin
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs1_p_addr[f] = rs_entries[rs_evict_sel[f]].rs1_p_addr;
            rs2_p_addr[f] = rs_entries[rs_evict_sel[f]].rs2_p_addr;
        end
    end

    //Stage Registers
    always_comb begin
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs_fu_stage_reg_n[f].rvfi_stuff          = rs_entries[rs_evict_sel[f]].rvfi_stuff;
            rs_fu_stage_reg_n[f].rvfi_stuff.commit   = rs_entries[rs_evict_sel[f]].rvfi_stuff.commit & rs_evict_valid[f]; //Only commit if we're actually sending it
            rs_fu_stage_reg_n[f].rvfi_stuff.rs1_data = prf_rs1_data[f];
            rs_fu_stage_reg_n[f].rvfi_stuff.rs2_data = prf_rs2_data[f];
            rs_fu_stage_reg_n[f].fu_op               = rs_entries[rs_evict_sel[f]].fu_op;
            rs_fu_stage_reg_n[f].fu_out_sel          = rs_entries[rs_evict_sel[f]].fu_out_sel;
            rs_fu_stage_reg_n[f].a                   = rs_entries[rs_evict_sel[f]].fu_in1 == alu_in1_pc ? rs_entries[rs_evict_sel[f]].rvfi_stuff.pc : prf_rs1_data[f];
            rs_fu_stage_reg_n[f].b                   = rs_entries[rs_evict_sel[f]].fu_in2 == alu_in2_imm ? rs_entries[rs_evict_sel[f]].imm : prf_rs2_data[f];
            rs_fu_stage_reg_n[f].rd_p_addr           = rs_entries[rs_evict_sel[f]].rvfi_stuff.commit & rs_evict_valid[f] ? rs_entries[rs_evict_sel[f]].rd_p_addr : '0;
            rs_fu_stage_reg_n[f].rob_addr            = rs_entries[rs_evict_sel[f]].rvfi_stuff.commit & rs_evict_valid[f] ? rs_entries[rs_evict_sel[f]].rob_addr : '0;
            rs_fu_stage_reg_n[f].prediction          = rs_entries[rs_evict_sel[f]].prediction;
            rs_fu_stage_reg_n[f].prediction_target   = rs_entries[rs_evict_sel[f]].prediction_target;
            rs_fu_stage_reg_n[f].br_mask             = rs_entries[rs_evict_sel[f]].br_mask;
            rs_fu_stage_reg_n[f].mask_addr           = rs_entries[rs_evict_sel[f]].mask_addr;
        end
    end

    //Aliases
    always_comb begin
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            
        end
    end
        

endmodule   

/*
    //Cycle 1
    slti gets issued, completed by fu
    rs: valid = 1, rob_addr = 15
    rob: valid = 0

    //Cycle 2
    slti finishes, commits to rob, but still waiting for mul
    rs: valid = 0, rob addr = 15
    rob: valid = 1 

    //Cycle 3
    rs: valid = 0, rob addr = 15
    rob: valid = 0
*/
