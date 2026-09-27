/*
    MODULE DESCRIPTION

    Reservation Station Module

    INTERFACE REQUIREMENTS:
    - CDB ADDR NEEDS TO BE 0 WHEN NOT SENDING

*/

module rs_muldiv
import params::*;
import rv32im_types::*;
#(
    parameter RS_DEPTH_LOG2 = RS_MULDIV_DEPTH_LOG2,
    parameter FU_NUM = FU_MULDIV_NUM
)(
    input logic clk,
    input logic rst,

    // From Dispatch
    input logic [BACKEND_WIDTH-1:0] rs_sel,

    // From CDB
    input logic cdb_valid [CDB_NUM-1],
    input logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr[CDB_NUM-1],        //Snoop physical address of cdb          

    // To Physical Register File
    output logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr[FU_NUM],
    output logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr[FU_NUM],
    input logic [31:0] prf_rs1_data[FU_NUM], 
    input logic [31:0] prf_rs2_data[FU_NUM],

    // Backpressure
    output logic dp_rs_bp,
    input logic dp_rs_stall,
    
    //Flushing logic
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,
    input logic [BR_MASK_LEN-1:0] mask_clear,

    // Stage Reg
    input dp_res_stage_reg_t dp_res_stage_reg[BACKEND_WIDTH],
    output rs_fu_stage_reg_t rs_fu_stage_reg_n[FU_NUM],

    input logic div_busy,
    input logic bypass_busy,

    output logic bypass[FU_NUM],
    output logic a_bypass_valid [FU_NUM], 
    output logic b_bypass_valid [FU_NUM]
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
    logic                       rs_evict_valid[FU_NUM];                //Should we actually evict this slot?
    logic [RS_DEPTH_LOG2   : 0] rs_empty_count;                             //How many empty slots we have

    assign dp_rs_bp = rs_empty_count < (RS_DEPTH_LOG2+1)'(rs_sel_count);                   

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
                if(rs_entries[i].rvfi_stuff.commit)begin
                    for (integer unsigned j = 0; j < unsigned'(CDB_NUM-1); j++) begin
                        if (cdb_rd_p_addr[j] ==  rs_entries[i].rs1_p_addr & rs_entries[i].rvfi_stuff.commit & cdb_valid[j]) begin
                            rs_entries[i].rs1_v <= '1;
                        end
                        if (cdb_rd_p_addr[j] ==  rs_entries[i].rs2_p_addr & rs_entries[i].rvfi_stuff.commit & cdb_valid[j]) begin
                            rs_entries[i].rs2_v <= '1;
                        end

                    end
                end
            end

            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if(rs_entries[i].rvfi_stuff.commit)begin
                    rs_entries[i].br_mask <= rs_entries[i].br_mask & mask_clear;
                end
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
                for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                    if (rs_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        rs_entries[i].rvfi_stuff.commit <= '0;
                    end
                end
            end
        end
    end

    logic rs_entry_claimed [RS_SIZE];
    logic rs_entry_evicted [RS_SIZE];

    //RS Entry Instruction
    //Select which empty slots to fill in, and how many slots we have left
    always_comb begin
        // Track which slots have already been claimed by an earlier lane
        for (integer i = 0; i < RS_SIZE; i++)
            rs_entry_claimed[i] = '0;
        
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            rs_entry_sel[s] = '0;
            rs_entry_valid[s]   = '0;
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if ((!rs_entries[i].rvfi_stuff.commit | rs_entry_evicted[i]) && !rs_entry_claimed[i] && !rs_entry_valid[s] && rs_sel[s]) begin
                    rs_entry_sel[s] = RS_DEPTH_LOG2'(i);
                    rs_entry_claimed[i]     = '1;  // reserve for this lane
                    rs_entry_valid[s]       = '1;  //Acts as a break
                end 
            end
        end

        rs_empty_count = '0;
        for (integer unsigned i = 0; i < RS_SIZE; i++)
            if ((!rs_entries[i].rvfi_stuff.commit | rs_entry_evicted[i])) rs_empty_count = rs_empty_count + 1'b1;
    end

    // Bypass Detection 
    always_comb begin 
        

    end

    //RS Evict Instruction
    //Select which ready instructions to send out, and how many we can send out
    always_comb begin
        for (integer i = 0; i < RS_SIZE; i++)
            rs_entry_evicted[i] = 1'b0;

        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs_evict_sel[f]   = '0;
            rs_evict_valid[f] = '0;
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if (rs_entries[i].rvfi_stuff.commit && rs_entries[i].rs1_v && rs_entries[i].rs2_v
                    && !rs_entry_evicted[i] && !rs_evict_valid[f]
                    && !(rs_entries[i].fu_out_sel && (div_busy || bypass_busy) )) begin
                    rs_evict_sel[f]     = RS_DEPTH_LOG2'(i);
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
            rs_fu_stage_reg_n[f].a                   = prf_rs1_data[f];
            rs_fu_stage_reg_n[f].b                   = prf_rs2_data[f];
            rs_fu_stage_reg_n[f].rd_p_addr           = rs_entries[rs_evict_sel[f]].rd_p_addr;
            rs_fu_stage_reg_n[f].rob_addr            = rs_entries[rs_evict_sel[f]].rob_addr;
            rs_fu_stage_reg_n[f].prediction          = rs_entries[rs_evict_sel[f]].prediction;
            rs_fu_stage_reg_n[f].prediction_target   = rs_entries[rs_evict_sel[f]].prediction_target;
            rs_fu_stage_reg_n[f].br_mask             = rs_entries[rs_evict_sel[f]].br_mask;
            rs_fu_stage_reg_n[f].mask_addr           = rs_entries[rs_evict_sel[f]].mask_addr;

            rs_fu_stage_reg_n[f].pht_counter         = '0;
            rs_fu_stage_reg_n[f].pht_index           = '0;
            
            
            // --- Bypass detection (after a and b are resolved) ---

            a_bypass_valid[f] = ~|rs_fu_stage_reg_n[f].a[31:1]; // upper 30 bits are zero
            b_bypass_valid[f] = ~|rs_fu_stage_reg_n[f].b[31:1]; //
            bypass[f] = (a_bypass_valid[f]) | (b_bypass_valid[f] );
            
            
        end
    end
        

endmodule   
