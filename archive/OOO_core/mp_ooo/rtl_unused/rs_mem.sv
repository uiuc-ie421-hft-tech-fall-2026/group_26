/*
    MODULE DESCRIPTION

    Reservation Station Module

    INTERFACE REQUIREMENTS:
    - CDB ADDR NEEDS TO BE 0 WHEN NOT SENDING

*/

module rs_mem
import params::*;
import rv32im_types::*;
#(
    parameter FU_NUM = FU_MEM_NUM
)(
    input logic clk,
    input logic rst,

    // From Dispatch
    input logic [BACKEND_WIDTH-1:0] lq_sel, // High if incoming instruction is a load
    input logic [BACKEND_WIDTH-1:0] sq_sel, // High if incoming instruction is a store

    // From CDB
    input logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr_i[CDB_NUM],        //Snoop physical address of cdb                             
    
    // To Physical Register File
    output logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr[RS_MEM_ADDER_NUM],
    output logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr,
    input logic [31:0] prf_rs1_data[RS_MEM_ADDER_NUM], 
    input logic [31:0] prf_rs2_data,

    // Backpressure
    output logic dp_lq_bp,
    output logic dp_sq_bp,
    input logic dp_rs_stall, // Don't Insert Signal
    
    // To DCACHE (Write-back, Write-Allocate)
    output   logic   [31:0]                  dcache_addr,
    output   logic   [3:0]                   dcache_rmask,
    output   logic   [3:0]                   dcache_wmask,
    output   logic                           dcache_pload,
    input    logic   [CACHE_LINE_SIZE-1:0]   dcache_rdata,
    output   logic   [31:0]                  dcache_wdata,
    input    logic                           dcache_resp, 
    input    logic                           dcache_acc, //If hit, acc and resp at same time
    input    logic   [$clog2(DCACHE_NUM_MSHR)-1:0]  dcache_req_id, // Only given if Dcache Miss
    input    logic   [$clog2(DCACHE_NUM_MSHR)-1:0]  dcache_resp_id,  

    //Flushing Logic 
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    //Committing Logic
    input logic [BR_MASK_LEN-1:0] mask_clear,

    //From ROB
    input logic [ROB_DEPTH_LOG2:0] rob_tail,    //Compare this to store w age 0 to check if we can store
        
    // Stage Reg
    input dp_res_stage_reg_t dp_res_stage_reg[BACKEND_WIDTH],

    //Output to CDB
    output monitor_struct_t cdb_rvfi_stuff[FU_MEM_NUM],
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr_o[FU_MEM_NUM],
    output logic [ROB_DEPTH_LOG2:0] cdb_rob_addr[FU_MEM_NUM],
    output logic [BR_MASK_LEN-1:0] cdb_br_mask[FU_MEM_NUM]
);

    localparam LQ_SIZE    = 1 << RS_LQ_DEPTH_LOG2;
    localparam SQ_SIZE    = 1 << RS_SQ_DEPTH_LOG2;
    localparam RS_SIZE    = LQ_SIZE + SQ_SIZE;    //Total Size of both

    rs_mem_reg_t      lq_entries      [LQ_SIZE];
    logic [31:0]      lq_entries_next_dmem_addr  [LQ_SIZE];
    logic [3:0]       lq_entries_next_dmem_rmask [LQ_SIZE];
    logic [31:0]      lq_entries_next_dmem_rdata [LQ_SIZE];
    logic [31:0]      lq_entries_next_rd_data [LQ_SIZE];
              
    rs_mem_reg_t      sq_entries      [SQ_SIZE];
    rs_mem_reg_t      sq_entries_next [SQ_SIZE]; 

    //Selection Count Variables
    logic [$clog2(BACKEND_WIDTH+1)-1:0] lq_sel_count;
    logic [$clog2(BACKEND_WIDTH+1)-1:0] sq_sel_count;

    //Age Tracking Variables
    logic [$clog2(RS_SIZE):0] global_age;
    logic [$clog2(RS_SIZE):0] insert_age [BACKEND_WIDTH]; // Age Per Incoming Instructions if Load/Store

    //Entry and Eviction variables
    logic                          rs_entry_valid [BACKEND_WIDTH];            //Should we actually fill this slot?
    logic                          rs_evict_valid [FU_NUM];                       //Should we actually evict this slot?
    logic                          rs_evict_type_0;                               //1 is load, 0 is store
    logic [$clog2(FU_NUM)     : 0] rs_evict_count;                                //How many cdb broadcasts do we have this cycle?
    
    logic [RS_LQ_DEPTH_LOG2-1 : 0] rs_lq_entry_sel[BACKEND_WIDTH];            //Which slots to fill
    logic [RS_LQ_DEPTH_LOG2-1 : 0] rs_lq_evict_sel[FU_NUM];                       //Which entries to send out
    logic [RS_LQ_DEPTH_LOG2   : 0] rs_lq_empty_count;                             //How many empty slots we have

    logic [RS_SQ_DEPTH_LOG2-1 : 0] rs_sq_entry_sel[BACKEND_WIDTH];            //Which slots to fill
    logic [RS_SQ_DEPTH_LOG2   : 0] rs_sq_empty_count;                             //How many empty slots we have
    logic rs_sq_pload_valid [SQ_SIZE];
    logic rs_sq_pload_valid_next [SQ_SIZE];

    assign dp_lq_bp = rs_lq_empty_count < (RS_LQ_DEPTH_LOG2+1)'(lq_sel_count);                        //Stall if we can't accept (note that sel wont be gated by backpressure)
    assign dp_sq_bp = rs_sq_empty_count < (RS_SQ_DEPTH_LOG2+1)'(sq_sel_count);         

    //Address Calculator Variables
    logic                           addr_entry_valid    [RS_MEM_ADDER_NUM]; //Are we validating an address?
    logic                           addr_entry_type     [RS_MEM_ADDER_NUM]; //1 is load, 0 is store
    logic [RS_LQ_DEPTH_LOG2-1 : 0]  addr_entry_lq_sel   [RS_MEM_ADDER_NUM]; //Which load address are we validating?
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  addr_entry_sq_sel   [RS_MEM_ADDER_NUM]; //Which store address are we validating?

    //Pipelined Address Calculator Variables
    logic                           addr_pipe_valid    [RS_MEM_ADDER_NUM]; 
    logic                           addr_pipe_type     [RS_MEM_ADDER_NUM]; 
    logic [RS_LQ_DEPTH_LOG2-1 : 0]  addr_pipe_lq_sel   [RS_MEM_ADDER_NUM];
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  addr_pipe_sq_sel   [RS_MEM_ADDER_NUM]; 
    logic [31:0]                    addr_pipe_rs1_data [RS_MEM_ADDER_NUM];
    logic [31:0]                    addr_pipe_imm      [RS_MEM_ADDER_NUM];
    logic [31:0]                    addr_pipe_result   [RS_MEM_ADDER_NUM];
    logic sq_shifted_last;                                                  //If sq shifted we need to write to pos-1

    //Dcache Service Variables
    logic                           lq_entry_sendable   [LQ_SIZE]; //WHich entries can we send right now?
    logic                           sq_entry_sendable; //Sendable only if age = 0, and address is valid
    logic                           sq_entry_ploadable [SQ_SIZE];
    logic                           send_entry_valid;  //Are we even sending right now?
    logic                           send_entry_type;   //Are we sending load(1) or store(0)? Prioritize store if possible
    logic [RS_LQ_DEPTH_LOG2-1 : 0]  send_entry_lq_sel; //Which load entry are we sending to dcache?
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  send_entry_sq_sel;
    logic                           send_entry_pload;
    logic [3:0]                     send_entry_rmask;
    logic [3:0]                     send_entry_wmask;
    logic [31:0]                    send_entry_wdata;

    //Request Latching
    logic                           dcache_waiting_for_acc;
    logic   [31:0]                  dcache_addr_latch;
    
    logic   [3:0]                   dcache_rmask_latch;
    logic   [3:0]                   dcache_wmask_latch;
    logic   [31:0]                  dcache_wdata_latch;
    logic                           dcache_pload_latch;
    logic                           send_entry_type_latch;      //We need to latch these to make sure that on an accept the new request is not the same as the old request
    logic [RS_LQ_DEPTH_LOG2-1 : 0]  send_entry_lq_sel_latch;
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  send_entry_sq_sel_latch; //TODO Might be able to reduce area by combining send_entry_sq_sel and send_entry_lq_sel
    
    logic                           lq_store_match      [LQ_SIZE]; // If older store match and we already requested, set req_valid to 0
    logic   [$clog2(DCACHE_NUM_MSHR)-1:0]  lq_req_id    [LQ_SIZE];
    logic                           req_valid           [LQ_SIZE]; // If we sent a request to mem and is waiting for response.
    logic                           resp_valid          [LQ_SIZE]; // If responded, we don't need to request again (always need this)   

    //Stuff for storing
    logic                           sq_send_bypass_head;
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  sq_send_idx;
    rs_mem_reg_t                    sq_send_entry;
    logic                           sq_age_ready; 

    ///////////////////////////////////
    //////////Selection Count//////////
    ///////////////////////////////////

    always_comb begin
        lq_sel_count = '0;
        sq_sel_count = '0;
        for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
            lq_sel_count = lq_sel_count + lq_sel[i];
            sq_sel_count = sq_sel_count + sq_sel[i];
        end
    end
    
    ///////////////////////////////////
    ////////Entry Update System////////
    ///////////////////////////////////

    always_ff @ (posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 0; i < SQ_SIZE; i++) sq_entries[i] <= '0;
            for (integer unsigned i = 0; i < LQ_SIZE; i++) lq_entries[i] <= '0; 
        end else begin        
            //This is here to avoid multiple always_ff drivers
            //Put at the top to deprioritize it
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                lq_entries[i].rvfi_stuff.rd_data <= lq_entries_next_rd_data[i];  
                lq_entries[i].rvfi_stuff.dmem_rdata <= lq_entries_next_dmem_rdata[i];
                lq_entries[i].rvfi_stuff.dmem_rmask <= lq_entries_next_dmem_rmask[i]; 
                lq_entries[i].rvfi_stuff.dmem_addr <= lq_entries_next_dmem_addr[i];
            end
            
            //If the first eviction is a load, set the commit to 0
            if (rs_evict_valid[0] & rs_evict_type_0) begin
                lq_entries[rs_lq_evict_sel[0]].rvfi_stuff.commit <= '0;
            end
            
            //Check the rest of the evictions
            for (integer unsigned f = 1; f < FU_NUM; f++) begin             
                if (rs_evict_valid[f]) begin
                    lq_entries[rs_lq_evict_sel[f]].rvfi_stuff.commit <= '0;
                end
            end
            
            //Reduce Load Queue age by how many evictions we have
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                lq_entries[i].age <= lq_entries[i].age - rs_evict_count;
            end 

            //CDB Snooping for rs1 only (load don't use rs2)
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                for (integer unsigned j = 0; j < CDB_NUM; j++) begin
                    if (cdb_rd_p_addr_i[j] ==  lq_entries[i].rs1_p_addr && lq_entries[i].rvfi_stuff.commit) begin
                        lq_entries[i].rs1_v <= '1;
                    end
                end
            end

            //Address Validation
            for (integer unsigned i = 0; i < RS_MEM_ADDER_NUM; i++) begin
                if (addr_entry_valid[i] & addr_entry_type[i]) begin
                    lq_entries[addr_entry_lq_sel[i]].rvfi_stuff.rs1_data <= prf_rs1_data[i];
                    lq_entries[addr_entry_lq_sel[i]].addr_inflight <= '1;
                end
                if (addr_pipe_valid[i] & addr_pipe_type[i]) begin
                    lq_entries[addr_pipe_lq_sel[i]].addr   <= addr_pipe_result[i];
                    lq_entries[addr_pipe_lq_sel[i]].addr_v <= '1;
                end
            end

            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                lq_entries[i].br_mask <= lq_entries[i].br_mask & mask_clear;
            end

            // Load entries are handled similarly to other reservation stations
            // Store entries act as a shift register, ordered by age
            // Insert data for each valid insert
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush) begin        //Only insert if its actually valid, and we are not backpressuring
                    if(lq_sel[s]) begin
                        lq_entries[rs_lq_entry_sel[s]].rvfi_stuff       <= dp_res_stage_reg[s].rvfi_stuff ;
                        lq_entries[rs_lq_entry_sel[s]].fu_op            <= dp_res_stage_reg[s].fu_op      ;
                        lq_entries[rs_lq_entry_sel[s]].imm              <= dp_res_stage_reg[s].imm        ;
                        lq_entries[rs_lq_entry_sel[s]].rd_p_addr        <= dp_res_stage_reg[s].rd_p_addr  ;
                        lq_entries[rs_lq_entry_sel[s]].rs1_p_addr       <= dp_res_stage_reg[s].rs1_p_addr ;
                        lq_entries[rs_lq_entry_sel[s]].rs2_p_addr       <= dp_res_stage_reg[s].rs2_p_addr ;
                        lq_entries[rs_lq_entry_sel[s]].rs1_v            <= dp_res_stage_reg[s].rs1_v      ; 
                        lq_entries[rs_lq_entry_sel[s]].rs2_v            <= dp_res_stage_reg[s].rs2_v      ; 
                        lq_entries[rs_lq_entry_sel[s]].rob_addr         <= dp_res_stage_reg[s].rob_addr   ;
                        lq_entries[rs_lq_entry_sel[s]].br_mask          <= dp_res_stage_reg[s].br_mask    ;
                        lq_entries[rs_lq_entry_sel[s]].age              <= insert_age[s][$clog2(RS_LQ_SIZE + RS_SQ_SIZE)-1:0];
                        lq_entries[rs_lq_entry_sel[s]].addr             <= '0;
                        lq_entries[rs_lq_entry_sel[s]].addr_inflight    <= '0;
                        lq_entries[rs_lq_entry_sel[s]].addr_v           <= '0;

                    end
                end
            end

            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                sq_entries[i] <= sq_entries_next[i];
            end
    
            //Flushing logic, always takes priority
            //If the branch mask at flush_addr is 1, then set commit to 0
            if (flush) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if (lq_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        lq_entries[i].rvfi_stuff.commit <= '0;
                    end
                end
            end
        end
    end

    //SQ_Entries needs to be a shift register
    //So that all the ages are ordered, and we only need to check the first slot if age is 0
    always_comb begin
        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
            sq_entries_next[i] = sq_entries[i];
        end

        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
            for (integer unsigned j = 0; j < CDB_NUM; j++) begin
                if (cdb_rd_p_addr_i[j] ==  sq_entries[i].rs1_p_addr && sq_entries[i].rvfi_stuff.commit) begin
                    sq_entries_next[i].rs1_v = '1;
                end
                if (cdb_rd_p_addr_i[j] ==  sq_entries[i].rs2_p_addr && sq_entries[i].rvfi_stuff.commit) begin
                    sq_entries_next[i].rs2_v = '1;
                end
            end
        end

        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
            sq_entries_next[i].age = sq_entries_next[i].age - rs_evict_count;
        end

        for (integer unsigned i = 0; i < RS_MEM_ADDER_NUM; i++) begin
            if (addr_entry_valid[i] & !addr_entry_type[i]) begin
                sq_entries_next[addr_entry_sq_sel[i]].rvfi_stuff.rs1_data = prf_rs1_data[i];
                sq_entries_next[addr_entry_sq_sel[i]].addr_inflight = '1;
            end
            if (addr_pipe_valid[i] & !addr_pipe_type[i]) begin
                sq_entries_next[addr_pipe_sq_sel[i] - sq_shifted_last].addr = addr_pipe_result[i];
                sq_entries_next[addr_pipe_sq_sel[i] - sq_shifted_last].addr_v = '1;
            end
        end

        //If we're sending something this cycle, we can always access rs2 data regardless if its a load or store
        if ((dcache_acc | !dcache_waiting_for_acc) & send_entry_valid) begin
            sq_entries_next[sq_send_idx].rvfi_stuff.rs2_data = prf_rs2_data;
        end

        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
            sq_entries_next[i].br_mask = sq_entries_next[i].br_mask & mask_clear;
        end

        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            if (rs_entry_valid[s] & !dp_rs_stall & !flush & sq_sel[s]) begin        
                sq_entries_next[rs_sq_entry_sel[s]].rvfi_stuff      = dp_res_stage_reg[s].rvfi_stuff ;
                sq_entries_next[rs_sq_entry_sel[s]].fu_op           = dp_res_stage_reg[s].fu_op      ;
                sq_entries_next[rs_sq_entry_sel[s]].imm             = dp_res_stage_reg[s].imm        ;
                sq_entries_next[rs_sq_entry_sel[s]].rd_p_addr       = dp_res_stage_reg[s].rd_p_addr  ;
                sq_entries_next[rs_sq_entry_sel[s]].rs1_p_addr      = dp_res_stage_reg[s].rs1_p_addr ;
                sq_entries_next[rs_sq_entry_sel[s]].rs2_p_addr      = dp_res_stage_reg[s].rs2_p_addr ;
                sq_entries_next[rs_sq_entry_sel[s]].rs1_v           = dp_res_stage_reg[s].rs1_v      ; 
                sq_entries_next[rs_sq_entry_sel[s]].rs2_v           = dp_res_stage_reg[s].rs2_v      ; 
                sq_entries_next[rs_sq_entry_sel[s]].rob_addr        = dp_res_stage_reg[s].rob_addr   ;
                sq_entries_next[rs_sq_entry_sel[s]].br_mask         = dp_res_stage_reg[s].br_mask    ;
                sq_entries_next[rs_sq_entry_sel[s]].age             = insert_age[s][$clog2(RS_LQ_SIZE + RS_SQ_SIZE)-1:0];
                sq_entries_next[rs_sq_entry_sel[s]].addr            = '0;
                sq_entries_next[rs_sq_entry_sel[s]].addr_inflight   = '0;
                sq_entries_next[rs_sq_entry_sel[s]].addr_v          = '0;
            end
        end
        
        if (flush) begin
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                if (sq_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                    sq_entries_next[i].rvfi_stuff.commit = '0;
                end
            end
        end
        
        //Shift if we evicted a store
        if (rs_evict_valid[0] & !rs_evict_type_0) begin
            for (integer unsigned i = 0; i < $unsigned(SQ_SIZE-1); i++) begin
                sq_entries_next[i] = sq_entries_next[i+1'b1]; 
            end
            sq_entries_next[SQ_SIZE-1].rvfi_stuff.commit = '0;
        end
    end

    //Store Forwarding kinda
    always_comb begin
        //use the physical SQ head
        sq_send_bypass_head = '0;
        sq_send_idx         = '0;

        //if the current head store is being evicted this cycle, then the next store to send is the post-shift head at slot 1
        if (rs_evict_valid[0] & !rs_evict_type_0) begin
            sq_send_bypass_head = '1;
            sq_send_idx         = RS_SQ_DEPTH_LOG2'(1);
        end

        sq_send_entry    = sq_entries[sq_send_idx];
    end
    
    ///////////////////////////////////
    ///////DCACHE Sending System///////
    ///////////////////////////////////

    always_ff @ (posedge clk) begin
        if (rst) begin
            dcache_waiting_for_acc  <= '0;
            dcache_addr_latch       <= '0;
            dcache_rmask_latch      <= '0;
            dcache_wmask_latch      <= '0;
            dcache_pload_latch     <= '0;
            dcache_wdata_latch      <= '0;
            send_entry_lq_sel_latch <= '0;
            send_entry_sq_sel_latch <= '0;
            send_entry_type_latch   <= '0;

            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                lq_req_id[i] <= '0;
                req_valid[i] <= '0;
            end

            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                rs_sq_pload_valid[i]      <= '0;
            end

        end else begin            
            //We can send a new request if we are not waiting for an accept signal
            //Or if the current request has been accepted
            if (dcache_acc | !dcache_waiting_for_acc) begin
                dcache_addr_latch   <= dcache_addr;
                dcache_rmask_latch  <= dcache_rmask;  
                dcache_wmask_latch  <= dcache_wmask; 
                dcache_pload_latch <= dcache_pload;
                dcache_wdata_latch  <= dcache_wdata;
                send_entry_lq_sel_latch <= send_entry_lq_sel;
                send_entry_sq_sel_latch <= send_entry_sq_sel;
                send_entry_type_latch   <= send_entry_type;
            end
            
            //We are waiting on an accept if we're sending something,
            //Or if the current one is accepted, but we have a new send
            if (send_entry_valid) begin
                dcache_waiting_for_acc <= '1;
            end else if (dcache_acc) begin
                dcache_waiting_for_acc <= '0;
            end
            
            //On an accept, we need to save the request ID for the request,
            //In order to response match later
            if (dcache_acc & send_entry_type_latch) begin
                lq_req_id[send_entry_lq_sel_latch] <= dcache_req_id;
                req_valid[send_entry_lq_sel_latch] <= '1; // Ensure no repeated load request
            end

            //If an older store matches load address, then we need to invalidate req_valid
            //This is below the upper assignment cuz we always prioritize this
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                if (lq_store_match[i]) req_valid[i] <= '0;
            end

            //Invalidate on insertion
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & lq_sel[s]) begin        
                    lq_req_id [rs_lq_entry_sel[s]]            <= '0;
                    req_valid [rs_lq_entry_sel[s]]            <= '0;
                end
            end

            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                rs_sq_pload_valid[i] <= rs_sq_pload_valid_next[i];
            end
        end 
    end   

    always_comb begin
        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
            rs_sq_pload_valid_next[i] = rs_sq_pload_valid[i];
        end
        
        if (dcache_acc & !send_entry_type_latch) begin
            if (sq_entries[send_entry_sq_sel_latch].rvfi_stuff.commit)
                rs_sq_pload_valid_next[send_entry_sq_sel_latch] = '1;
        end
    
        if (flush) begin
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                if (sq_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                    rs_sq_pload_valid_next[i] = '0;
                end
            end
        end
        
        //Shift if we evicted a store
        if (rs_evict_valid[0] & !rs_evict_type_0) begin
            for (integer unsigned i = 0; i < $unsigned(SQ_SIZE-1); i++) begin
                rs_sq_pload_valid_next[i] = rs_sq_pload_valid_next[i+1'b1]; 
            end
            rs_sq_pload_valid_next[SQ_SIZE-1] = '0;
        end
    end
    
    always_comb begin
        rs2_p_addr = sq_send_entry.rs2_p_addr;
        send_entry_rmask = '0;
        send_entry_wmask = '0;
        send_entry_wdata = '0;
        
        if (send_entry_valid & send_entry_type) begin // Load Type
            unique case (lq_entries[send_entry_lq_sel].fu_op)
                mem_op_lb, mem_op_lbu   : send_entry_rmask = 4'b0001 << lq_entries[send_entry_lq_sel].addr[1:0];
                mem_op_lh, mem_op_lhu   : send_entry_rmask = 4'b0011 << lq_entries[send_entry_lq_sel].addr[1:0];
                mem_op_lw               : send_entry_rmask = 4'b1111;
                default                 : ;
            endcase
        end
    
        if (send_entry_valid & !send_entry_type & !send_entry_pload) begin // Store Type
            unique case (sq_send_entry.fu_op)
                mem_op_sb: send_entry_wmask = 4'b0001 << sq_send_entry.addr[1:0];
                mem_op_sh: send_entry_wmask = 4'b0011 << sq_send_entry.addr[1:0];
                mem_op_sw: send_entry_wmask = 4'b1111;
                default  : ;
            endcase
            unique case (sq_send_entry.fu_op)
                mem_op_sb: send_entry_wdata[8  * sq_send_entry.addr[1:0] +: 8 ] = prf_rs2_data[7 :0];
                mem_op_sh: send_entry_wdata[16 * sq_send_entry.addr[1]   +: 16] = prf_rs2_data[15:0];
                mem_op_sw: send_entry_wdata = prf_rs2_data;
                default  : ;
            endcase
        end 
        
        dcache_addr   = '0;
        dcache_rmask  = '0;
        dcache_wmask  = '0;
        dcache_wdata  = '0;
        dcache_pload = '0;
        
        //If the last request has been accepted or there is no request pending
        //And the next request is valid, then we send the combinational output
        //Else we always take the latch value
        if ((dcache_acc | !dcache_waiting_for_acc) & send_entry_valid) begin
            dcache_addr   = send_entry_type ? lq_entries[send_entry_lq_sel].addr : sq_entries[send_entry_sq_sel].addr;
            dcache_rmask  = send_entry_rmask;
            dcache_wmask  = send_entry_wmask;
            dcache_wdata  = send_entry_wdata;
            dcache_pload  = send_entry_pload;
        end else if (!dcache_acc & dcache_waiting_for_acc) begin
            dcache_addr   = dcache_addr_latch;
            dcache_rmask  = dcache_rmask_latch;
            dcache_wmask  = dcache_wmask_latch;
            dcache_wdata  = dcache_wdata_latch;
            dcache_pload  = dcache_pload_latch;
        end

        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            lq_entries_next_dmem_rmask[i]   = lq_entries[i].rvfi_stuff.dmem_rmask;
            lq_entries_next_dmem_addr[i]    = lq_entries[i].rvfi_stuff.dmem_addr;
        end

        //Save the rmask and wmask here
        if (dcache_acc & send_entry_type_latch) begin // Load, save the rmask_latch until broadcast
            lq_entries_next_dmem_rmask[send_entry_lq_sel_latch] = dcache_rmask_latch; 
            lq_entries_next_dmem_addr[send_entry_lq_sel_latch]  = dcache_addr_latch;
        end // Store, we broadcast combinationally on accept
    end

    ///////////////////////////////////
    //////DCACHE Receiving System//////
    ///////////////////////////////////

    logic [31:0] dcache_decoded_data[LQ_SIZE]; // Decode the Data based on the type
    logic [31:0] lq_entry_address[LQ_SIZE];
    always_ff @ (posedge clk) begin
        if (rst) begin
            for(integer unsigned i = 0; i < LQ_SIZE; i++) begin
                resp_valid[i] <= '0;
            end
        end else begin
            if (dcache_resp & !dcache_acc) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    // ID should match if load address within responded cacheline range (done in Dcache)
                    if (req_valid[i] & (lq_req_id[i] == dcache_resp_id)) begin
                        resp_valid[i] <= '1;
                    end
                end
            end else if (dcache_resp & dcache_acc & send_entry_type_latch) begin
                //This is a hit, only respond to the previous request
                resp_valid[send_entry_lq_sel_latch] <= '1;
            end

            //If an older store matches load address, then we need to invalidate req_valid
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                if (lq_store_match[i]) resp_valid[i] <= '0;
            end

            //On insertion we gotta invalidate it
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & lq_sel[s]) begin
                    resp_valid[rs_lq_entry_sel[s]]            <= '0;
                end
            end
        end
    end
    
    always_comb begin
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            lq_entry_address[i] = lq_entries[i].addr;
            dcache_decoded_data[i] = dcache_rdata[32*lq_entry_address[i][4:2] +: 32];

            unique case (lq_entries[i].fu_op)
                mem_op_lb  : dcache_decoded_data[i] = {{24{dcache_decoded_data[i][ 7+ 8*lq_entry_address[i][1:0]]}}, dcache_decoded_data[i][8 *lq_entry_address[i][1:0] +: 8 ]};
                mem_op_lbu : dcache_decoded_data[i] = {{24{1'b0}}                                                  , dcache_decoded_data[i][8 *lq_entry_address[i][1:0] +: 8 ]};
                mem_op_lh  : dcache_decoded_data[i] = {{16{dcache_decoded_data[i][15+16*lq_entry_address[i][1]  ]}}, dcache_decoded_data[i][16*lq_entry_address[i][1]   +: 16]};
                mem_op_lhu : dcache_decoded_data[i] = {{16{1'b0}}                                                  , dcache_decoded_data[i][16*lq_entry_address[i][1]   +: 16]};
                mem_op_lw  : dcache_decoded_data[i] = dcache_decoded_data[i];
                default    : dcache_decoded_data[i] = 'x;
            endcase
        end
        for(integer unsigned i = 0; i < LQ_SIZE; i++)begin
            lq_entries_next_dmem_rdata[i] = lq_entries[i].rvfi_stuff.dmem_rdata;
            lq_entries_next_rd_data[i] = lq_entries[i].rvfi_stuff.rd_data;
        end
        
        if (dcache_resp & !dcache_acc) begin
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                // ID should match if load address within responded cacheline range (done in Dcache)
                if (req_valid[i] & (lq_req_id[i] == dcache_resp_id) & !resp_valid[i]) begin
                    // Update the read data
                    lq_entries_next_dmem_rdata[i] = dcache_rdata[32*lq_entry_address[i][4:2] +: 32];
                    lq_entries_next_rd_data[i] = dcache_decoded_data[i];
                end
            end
        end else if (dcache_resp & dcache_acc & send_entry_type_latch) begin
            lq_entries_next_dmem_rdata[send_entry_lq_sel_latch] = dcache_rdata[32*lq_entry_address[send_entry_lq_sel_latch][4:2] +: 32];
            lq_entries_next_rd_data[send_entry_lq_sel_latch] = dcache_decoded_data[send_entry_lq_sel_latch];
        end
    end
    
    ///////////////////////////////////
    /////////Sending Selection/////////
    ///////////////////////////////////

    //We always speculatively load
    //DONT LOAD WHEN:
    //Store is older, valid, address is ready, and store address matches the load address
    logic lq_send_found;
    logic [$clog2(LQ_SIZE + SQ_SIZE)-1:0] lq_send_best_age;
    logic any_lq_sendable;
    always_comb begin
        for(integer unsigned i = 0; i < LQ_SIZE; i++)begin
            lq_store_match[i] = '0;
            for (integer unsigned j = 0; j < SQ_SIZE; j++) begin
                if (lq_entries[i].age > sq_entries[j].age) begin
                    if (sq_entries[j].rvfi_stuff.commit & sq_entries[j].addr_v & (sq_entries[j].addr[31:2] == lq_entries[i].addr[31:2]))begin
                        lq_store_match[i] = '1;
                    end
                end
            end
                
            lq_entry_sendable[i] = '0;
            if(lq_entries[i].rvfi_stuff.commit && lq_entries[i].addr_v && !req_valid[i] && !lq_store_match[i]) begin
                lq_entry_sendable[i] = '1; 
            end
            if (dcache_acc & send_entry_type_latch) begin
                lq_entry_sendable[send_entry_lq_sel_latch] = '0;
            end
        end

        any_lq_sendable = '0;
        for (integer unsigned i = 0; i < LQ_SIZE; i++)
            any_lq_sendable = any_lq_sendable | lq_entry_sendable[i];

        for(integer unsigned i = 0; i < SQ_SIZE ; i++)begin
            sq_entry_ploadable[i] = (sq_entries[i].rvfi_stuff.commit & sq_entries[i].addr_v) 
            && (!dcache_waiting_for_acc | dcache_acc) 
            && (!rs_sq_pload_valid[i]);
        end

        //Choose which one to send
        //We only send if we are not waiting on an accept
        //Or if we are waiting on an accept, it has to be a new request (different load)
        send_entry_lq_sel = '0;
        lq_send_found = '0;
        lq_send_best_age = '1; // max value
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            if (lq_entry_sendable[i] 
                && (!dcache_waiting_for_acc | !send_entry_type_latch | send_entry_lq_sel_latch != (RS_LQ_DEPTH_LOG2)'(i))
                && (!lq_send_found | lq_entries[i].age < lq_send_best_age)) begin
                send_entry_lq_sel = (RS_LQ_DEPTH_LOG2)'(i);
                lq_send_best_age = lq_entries[i].age;
                lq_send_found = '1;
            end
        end

        send_entry_pload = '0;
        send_entry_sq_sel = '0;
        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin 
            if (sq_entry_ploadable[i] && (!dcache_waiting_for_acc | send_entry_type_latch | send_entry_sq_sel_latch != (RS_SQ_DEPTH_LOG2)'(i)) && !send_entry_pload) begin 
                send_entry_pload = '1;
                send_entry_sq_sel = (RS_SQ_DEPTH_LOG2)'(i);
            end
        end

        //Check if store age is ready
        sq_age_ready = (sq_send_entry.age == 0);

        //Bypass case:
        if (rs_evict_valid[0] & rs_evict_type_0 & (sq_send_entry.age == 1)) begin
            sq_age_ready = '1;
        end

        //Store at head bypass case:
        if (sq_send_bypass_head & (sq_send_entry.age == 1)) begin
            sq_age_ready = '1;
        end

        //Check if we can send a store
        //We only send a store if its effective head entry is valid
        //And we are not waiting on an accept
        //Or if the current request has been accepted this cycle
        sq_entry_sendable = (sq_send_entry.rvfi_stuff.commit &
                            sq_send_entry.addr_v &
                            sq_send_entry.rs2_v &
                            sq_age_ready) &&
                            (!dcache_waiting_for_acc | dcache_acc | send_entry_type_latch) &&
                            ((sq_send_entry.rob_addr == rob_tail) | (sq_send_entry.br_mask == '0));

        if (sq_entry_sendable) begin
            send_entry_sq_sel = sq_send_idx; 
            send_entry_pload = '0;
        end

        // Preloads yield to real loads
        if (any_lq_sendable)
            send_entry_pload = '0;

        //Check if we're actually sending something
        send_entry_valid = any_lq_sendable | send_entry_pload | sq_entry_sendable;
        send_entry_type  = sq_entry_sendable ? '0 :
                           any_lq_sendable   ? '1 :
                                               '0;
    end
    
    ///////////////////////////////////
    /////////////Age System////////////
    ///////////////////////////////////
    logic [$clog2(RS_SIZE):0] age_offset;
    always_comb begin
        global_age = ($clog2(RS_SIZE)+1)'(RS_SIZE - rs_lq_empty_count - rs_sq_empty_count - rs_evict_count);

        // Logic to Count the Loads and Stores and Insert them
        age_offset = global_age;
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            insert_age[s] = age_offset;
            if (rs_entry_valid[s] & !dp_rs_stall) age_offset = age_offset + 1'b1;
        end
    end

    ///////////////////////////////////
    //////Addr Calculation System//////
    ///////////////////////////////////

    logic rs_lq_addr_claimed [RS_SIZE];
    logic rs_sq_addr_claimed [RS_SIZE];
    logic [31:0]            addr_entry_rs1     [RS_MEM_ADDER_NUM];
    logic [31:0]            addr_entry_imm    [RS_MEM_ADDER_NUM];
    always_ff @ (posedge clk) begin
        for (integer unsigned i = 0; i < RS_MEM_ADDER_NUM; i++) begin
            if (rst) begin
                addr_pipe_valid     [i] <= '0;
                addr_pipe_type      [i] <= '0;
                addr_pipe_lq_sel    [i] <= '0;
                addr_pipe_sq_sel    [i] <= '0;
                addr_pipe_rs1_data  [i] <= '0;
                addr_pipe_imm       [i] <= '0;
            end else begin
                addr_pipe_valid     [i] <= addr_entry_valid [i];
                addr_pipe_type      [i] <= addr_entry_type  [i];
                addr_pipe_lq_sel    [i] <= addr_entry_lq_sel[i];
                addr_pipe_sq_sel    [i] <= addr_entry_sq_sel[i];
                addr_pipe_rs1_data  [i] <= addr_entry_rs1[i];
                addr_pipe_imm       [i] <= addr_entry_imm[i];

                // if (flush && lq_entries[addr_entry_lq_sel[i]].br_mask[flush_addr[...]]) 
                //     addr_pipe_valid[i] <= '0;
            end
        end
    end

    always_comb begin
        for (integer unsigned i = 0; i < RS_SIZE; i++) begin
            rs_lq_addr_claimed[i] = '0;
            rs_sq_addr_claimed[i] = '0;
        end
        
        for (integer unsigned i = 0; i < RS_MEM_ADDER_NUM; i++) begin
            addr_entry_sq_sel[i] = '0;
            addr_entry_lq_sel[i] = '0;
        end
        
        for (integer unsigned a = 0; a < RS_MEM_ADDER_NUM; a++) begin
            // Track which slots have already been claimed by an earlier lane
            addr_entry_valid[a] = '0;
            addr_entry_type[a] = '0;

            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                if (sq_entries[i].rvfi_stuff.commit && sq_entries[i].rs1_v && !sq_entries[i].addr_inflight && !rs_sq_addr_claimed[i] && !addr_entry_valid[a]) begin
                    addr_entry_sq_sel[a] = RS_SQ_DEPTH_LOG2'(i);
                    rs_sq_addr_claimed[i] = '1;  // reserve for this lane
                    addr_entry_valid[a] = '1;  //Acts as a break
                    addr_entry_type[a] = '0;
                end 
            end
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                if (lq_entries[i].rvfi_stuff.commit && lq_entries[i].rs1_v && !lq_entries[i].addr_inflight && !rs_lq_addr_claimed[i] && !addr_entry_valid[a]) begin
                    addr_entry_lq_sel[a] = RS_LQ_DEPTH_LOG2'(i); 
                    rs_lq_addr_claimed[i] = '1;  // reserve for this lane
                    addr_entry_valid[a] = '1;  //Acts as a break
                    addr_entry_type[a] = '1;
                end 
            end
        end

        for (integer unsigned a = 0; a < RS_MEM_ADDER_NUM; a++) begin
            rs1_p_addr[a] = addr_entry_type[a] ? lq_entries[addr_entry_lq_sel[a]].rs1_p_addr : sq_entries[addr_entry_sq_sel[a]].rs1_p_addr;
            addr_entry_rs1[a] = prf_rs1_data[a];
            addr_entry_imm[a] = addr_entry_type[a] ? lq_entries[addr_entry_lq_sel[a]].imm : sq_entries[addr_entry_sq_sel[a]].imm;

            //Happens the next cycle
            addr_pipe_result[a] = addr_pipe_rs1_data[a] + addr_pipe_imm[a];
        end
    end
    
    ///////////////////////////////////
    //////////RS Entry System//////////
    ///////////////////////////////////

    //Select which empty slots to fill in, and how many slots we have left
    logic rs_lq_entry_claimed [LQ_SIZE];
    logic rs_sq_entry_claimed [SQ_SIZE];
    always_comb begin
        // Track which slots have already been claimed by an earlier lane

        for (integer unsigned i= 0; i < LQ_SIZE; i++)begin
            rs_lq_entry_claimed[i] = '0;
        end
        for(integer unsigned i = 0; i < SQ_SIZE; i++)begin
             rs_sq_entry_claimed[i] = '0;
        end
        
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            rs_lq_entry_sel[s] = '0;
            rs_entry_valid[s]  = '0;
            rs_sq_entry_sel[s] = '0;

            if (lq_sel[s]) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if (!lq_entries[i].rvfi_stuff.commit && !rs_lq_entry_claimed[i] && !rs_entry_valid[s]) begin
                        rs_lq_entry_sel[s] = RS_LQ_DEPTH_LOG2'(i);
                        rs_lq_entry_claimed[i]     = '1;  // reserve for this lane
                        rs_entry_valid[s]          = '1;  //Acts as a break
                    end 
                end
            end else if (sq_sel[s]) begin
                for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                    if (!sq_entries[i].rvfi_stuff.commit && !rs_sq_entry_claimed[i] && !rs_entry_valid[s]) begin
                        rs_sq_entry_sel[s] = RS_SQ_DEPTH_LOG2'(i);
                        rs_sq_entry_claimed[i]     = '1;  // reserve for this lane
                        rs_entry_valid[s]          = '1;  //Acts as a break
                    end 
                end
            end
        end

        rs_lq_empty_count = '0;
        rs_sq_empty_count = '0;
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            if (!lq_entries[i].rvfi_stuff.commit) rs_lq_empty_count = rs_lq_empty_count + 1'b1;
        end
        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
            if (!sq_entries[i].rvfi_stuff.commit) rs_sq_empty_count = rs_sq_empty_count + 1'b1;
        end
    end

    ///////////////////////////////////
    ////////RS CDB Evict System////////
    ///////////////////////////////////

    always_ff @(posedge clk) begin
        if (rst) sq_shifted_last <= '0;
        else     sq_shifted_last <= rs_evict_valid[0] & !rs_evict_type_0;
    end

    //Find the valid instruction that has age 0
    always_comb begin
        //Age 0 check all load entries, and store position 0
        rs_lq_evict_sel[0] = '0;
        rs_evict_valid[0]  = '0;
        rs_evict_type_0 = '0;


        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            if (lq_entries[i].rvfi_stuff.commit && resp_valid[i] && !rs_evict_valid[0] && (lq_entries[i].age == '0) && !(flush & lq_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]])) begin
                rs_lq_evict_sel[0]  = RS_LQ_DEPTH_LOG2'(i);
                rs_evict_valid[0]   = '1;  
                rs_evict_type_0    = '1; //Load = 1, Store = 0
            end
        end
        if (sq_entries[0].rvfi_stuff.commit && sq_entries[0].rs2_v && sq_entries[0].addr_v && !rs_evict_valid[0] && (sq_entries[0].age == '0) && (sq_entries[0].rob_addr == rob_tail | sq_entries[0].br_mask == '0) && dcache_acc && !dcache_pload_latch && !send_entry_type_latch && !(flush & sq_entries[0].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]])) begin
            rs_evict_valid[0]   = '1;
            rs_evict_type_0    = '0;
        end


        
        //Age 1+ only check loads
        for (integer unsigned f = 1; f < FU_NUM; f++) begin
            rs_lq_evict_sel[f] = '0;
            rs_evict_valid[f]  = '0;
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                if (lq_entries[i].rvfi_stuff.commit && resp_valid[i] && lq_entries[i].addr_v && !rs_evict_valid[f] && (lq_entries[i].age == ($clog2(LQ_SIZE + SQ_SIZE))'(f))) begin
                    rs_lq_evict_sel[f]  = RS_LQ_DEPTH_LOG2'(i);
                    rs_evict_valid[f]   = rs_evict_valid[f-1];      //Validation propagates through the broadcast, so if a position becomes 0, the next ones are also 0
                end
            end
        end

        //How many things we are evicting
        rs_evict_count = '0;
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs_evict_count = rs_evict_count + rs_evict_valid[f];
        end
    end

    ///////////////////////////////////
    ///////CDB Broadcast Assigns///////
    ///////////////////////////////////

    rs_mem_reg_t rs_evict[FU_NUM];
    always_comb begin
        //CDB slot 0 broadcast can be a store
        rs_evict[0] = rs_evict_type_0 ? lq_entries[rs_lq_evict_sel[0]] : sq_entries[0];
        cdb_rvfi_stuff[0]             = rs_evict[0].rvfi_stuff;
        cdb_rvfi_stuff[0].commit      = rs_evict[0].rvfi_stuff.commit & rs_evict_valid[0]; //Only commit if we're actually sending it
        cdb_rvfi_stuff[0].rd_data     = rs_evict_type_0 ? rs_evict[0].rvfi_stuff.rd_data : '0;
        cdb_rvfi_stuff[0].dmem_addr   = rs_evict_type_0 ? rs_evict[0].rvfi_stuff.dmem_addr  : dcache_addr_latch; 
        cdb_rvfi_stuff[0].dmem_rmask  = rs_evict_type_0 ? rs_evict[0].rvfi_stuff.dmem_rmask : '0;
        cdb_rvfi_stuff[0].dmem_rdata  = rs_evict_type_0 ? rs_evict[0].rvfi_stuff.dmem_rdata : '0;
        cdb_rvfi_stuff[0].dmem_wmask  = rs_evict_type_0 ? '0 : dcache_wmask_latch;
        cdb_rvfi_stuff[0].dmem_wdata  = rs_evict_type_0 ? '0 : dcache_wdata_latch;
        cdb_rob_addr[0]               = rs_evict[0].rvfi_stuff.commit & rs_evict_valid[0] ? rs_evict[0].rob_addr : '0;
        cdb_rd_p_addr_o[0]            = rs_evict[0].rd_p_addr;
        cdb_br_mask[0]                = rs_evict[0].br_mask;

        //Anything above cdb[0] broadcasted are loads
        for (integer unsigned f = 1; f < FU_NUM; f++) begin
            rs_evict[f] = lq_entries[rs_lq_evict_sel[f]];

            cdb_rvfi_stuff[f]            = rs_evict[f].rvfi_stuff;
            cdb_rvfi_stuff[f].commit     = rs_evict[f].rvfi_stuff.commit & rs_evict_valid[f]; //Only commit if we're actually sending it
            cdb_rvfi_stuff[f].rs2_addr   = '0;
            cdb_rvfi_stuff[f].rs2_data   = '0;
            cdb_rvfi_stuff[f].dmem_wmask = '0;
            cdb_rvfi_stuff[f].dmem_wdata = '0;
            cdb_rob_addr[f]              = rs_evict[f].rvfi_stuff.commit & rs_evict_valid[f] ? rs_evict[f].rob_addr : '0;
            cdb_rd_p_addr_o[f]           = rs_evict[f].rd_p_addr;
            cdb_br_mask[f]               = rs_evict[f].br_mask;
        end
    end

    //Aliases
    always_comb begin
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            
        end
    end
        
endmodule   
