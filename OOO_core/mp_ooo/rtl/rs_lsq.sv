module rs_lsq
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
    input logic                      cdb_valid      [CDB_NUM-1],
    input logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr_i[CDB_NUM-1],
    input logic [31:0]               cdb_rd_data_i  [CDB_NUM-1],                         
    
    // Backpressure
    output logic    dp_lq_bp,
    output logic    dp_sq_bp,
    input  logic    dp_rs_stall,
    
    // To DCACHE
    output   logic   [31:0]                         dcache_addr,
    output   logic                                  dcache_read,
    output   logic   [3:0]                          dcache_wmask,
    output   logic                                  dcache_pload,
    input    logic   [CACHE_LINE_SIZE-1:0]          dcache_rdata,
    output   logic   [31:0]                         dcache_wdata,
    input    logic                                  dcache_resp, 
    input    logic                                  dcache_acc,
    input    logic   [31:0]                         dcache_raddr,  

    //Flushing Logic 
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    //Committing Logic
    input logic [BR_MASK_LEN-1:0] mask_clear,

    //From ROB
    input logic [ROB_DEPTH_LOG2:0] rob_tail,
    input logic [ROB_DEPTH_LOG2:0] rob_tail_next,
        
    // Stage Reg
    input dp_res_stage_reg_t dp_res_stage_reg[BACKEND_WIDTH],

    //Output to CDB
    output monitor_struct_t cdb_rvfi_stuff[FU_MEM_NUM],
    output logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr_o[FU_MEM_NUM],
    output logic [ROB_DEPTH_LOG2:0] cdb_rob_addr[FU_MEM_NUM],
    
    //Checkpoint logic, from Dispatch
    input logic                         checkpoint     [BACKEND_WIDTH],
    input logic [$clog2(BR_MASK_LEN):0] checkpoint_addr[BACKEND_WIDTH]
);

    localparam LQ_SIZE    = 1 << RS_LQ_DEPTH_LOG2;
    localparam SQ_SIZE    = 1 << RS_SQ_DEPTH_LOG2;
    localparam RS_SIZE    = LQ_SIZE + SQ_SIZE;

    rs_mem_reg_t      lq_entries      [LQ_SIZE];
    logic [SQ_SIZE-1:0] lq_sq_dep_mask [LQ_SIZE];
    logic [31:0] lq_addr [LQ_SIZE];
    logic lq_addr_valid [LQ_SIZE];
              
    rs_mem_reg_t      sq_entries      [SQ_SIZE];
    logic [RS_SQ_DEPTH_LOG2:0] sq_head;
    logic [RS_SQ_DEPTH_LOG2:0] sq_tail;
    logic [RS_SQ_DEPTH_LOG2:0] sq_head_checkpoint      [BR_MASK_LEN];
    logic sq_committed [SQ_SIZE];
    logic [31:0] sq_addr [SQ_SIZE];
    logic sq_addr_valid [SQ_SIZE];
    logic sq_broadcasted [SQ_SIZE];

    //Selection Count Variables
    logic [$clog2(BACKEND_WIDTH+1)-1:0] lq_sel_count;
    logic [$clog2(BACKEND_WIDTH+1)-1:0] sq_sel_count;

    //Entry and Eviction variables
    logic                          rs_entry_valid [BACKEND_WIDTH];
    logic                          rs_evict_valid [FU_NUM];
    
    logic [RS_LQ_DEPTH_LOG2-1 : 0] rs_lq_entry_sel[BACKEND_WIDTH];
    logic [RS_LQ_DEPTH_LOG2-1 : 0] rs_lq_evict_sel[FU_NUM-1];
    logic [RS_LQ_DEPTH_LOG2   : 0] rs_lq_empty_count;

    logic [RS_SQ_DEPTH_LOG2-1 : 0] rs_sq_entry_sel[BACKEND_WIDTH];
    logic [RS_SQ_DEPTH_LOG2-1 : 0] rs_sq_evict_sel;
    logic [RS_SQ_DEPTH_LOG2   : 0] rs_sq_empty_count;
    logic rs_sq_pload_valid [SQ_SIZE];

    assign dp_lq_bp = rs_lq_empty_count < (RS_LQ_DEPTH_LOG2+1)'(lq_sel_count);
    assign dp_sq_bp = rs_sq_empty_count < (RS_SQ_DEPTH_LOG2+1)'(sq_sel_count);

    //Dcache Service Variables
    logic                           lq_entry_sendable   [LQ_SIZE];
    logic                           sq_entry_sendable;
    logic                           sq_entry_ploadable [SQ_SIZE];
    logic                           send_entry_valid;
    logic                           send_entry_type;
    logic [RS_LQ_DEPTH_LOG2-1 : 0]  send_entry_lq_sel;
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  send_entry_sq_sel;
    logic                           send_entry_pload;
    logic                           send_entry_read;
    logic [3:0]                     send_entry_wmask;
    logic [31:0]                    send_entry_wdata;

    //Request Latching
    logic                           dcache_waiting_for_acc;
    logic   [31:0]                  dcache_addr_latch;
    logic                           dcache_read_latch;
    logic   [3:0]                   dcache_wmask_latch;
    logic   [31:0]                  dcache_wdata_latch;
    logic                           dcache_pload_latch;
    logic                           send_entry_type_latch;
    logic [RS_LQ_DEPTH_LOG2-1 : 0]  send_entry_lq_sel_latch;
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  send_entry_sq_sel_latch;
    logic [31:0] dcache_decoded_data[LQ_SIZE];

    logic                                lq_store_match      [LQ_SIZE];
    logic                                lq_evictable        [LQ_SIZE];
    logic                                req_valid            [LQ_SIZE];
    logic                                resp_valid           [LQ_SIZE];

    //Stuff for storing
    logic [RS_SQ_DEPTH_LOG2-1 : 0]  sq_send_idx;
    rs_mem_reg_t                    sq_send_entry;
    logic                           sq_entries_broadcasted [SQ_SIZE];

    logic [RS_SQ_DEPTH_LOG2:0] sq_offset[BACKEND_WIDTH];
    logic [RS_SQ_DEPTH_LOG2:0] head_offset;
    
    // Pre-register (combinational) CDB outputs
    monitor_struct_t           cdb_rvfi_stuff_pre [FU_MEM_NUM];
    logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr_o_pre[FU_MEM_NUM];
    logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr_pre   [FU_MEM_NUM];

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
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin 
                lq_entries[i] <= '0; 
                lq_sq_dep_mask[i] <= '0;
            end
            for (integer unsigned i = 0; i < BR_MASK_LEN; i++) sq_head_checkpoint[i] <= '0;
            sq_head <= '0;
            sq_tail <= '0;

        end else begin        
            if (dcache_resp) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if ((lq_addr[i][31:5] == dcache_raddr[31:5]) & lq_addr_valid[i] & (!resp_valid[i] | lq_store_match[i])) begin
                        lq_entries[i].rvfi_stuff.rd_data <= dcache_decoded_data[i];  
                        lq_entries[i].rvfi_stuff.dmem_rdata <= dcache_rdata[32*lq_addr[i][4:2] +: 32];
                    end
                end
            end
            
            for (integer unsigned f = 0; f < unsigned'(FU_NUM-1); f++) begin             
                if (rs_evict_valid[f]) begin
                    lq_entries[rs_lq_evict_sel[f]].rvfi_stuff.commit <= '0;
                end
            end

            //CDB Snooping for rs1 only (load don't use rs2)
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                for (integer unsigned j = 0; j < unsigned'(CDB_NUM-1); j++) begin
                    if (cdb_rd_p_addr_i[j] == lq_entries[i].rs1_p_addr && lq_entries[i].rvfi_stuff.commit && cdb_valid[j]) begin
                        lq_entries[i].rs1_v <= '1;
                        lq_entries[i].rvfi_stuff.rs1_data <= cdb_rd_data_i[j];
                    end
                end
            end

            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                lq_entries[i].br_mask <= lq_entries[i].br_mask & mask_clear;
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & lq_sel[s]) begin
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

                    // Base mask: every currently-valid SQ entry is older
                    for (integer unsigned j = 0; j < SQ_SIZE; j++) begin
                        lq_sq_dep_mask[rs_lq_entry_sel[s]][j] <= sq_entries[j].rvfi_stuff.commit;
                    end

                    // Same-cycle stores from earlier dispatch slots are also older
                    for (integer unsigned sp = 0; sp < s; sp++) begin
                        if (sq_sel[sp] & rs_entry_valid[sp]) begin
                            lq_sq_dep_mask[rs_lq_entry_sel[s]][rs_sq_entry_sel[sp]] <= 1'b1;
                        end
                    end
                end
            end

            if (dcache_acc && !send_entry_type_latch && !dcache_pload_latch && sq_committed[sq_tail[RS_SQ_DEPTH_LOG2-1:0]]) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    lq_sq_dep_mask[i][sq_tail[RS_SQ_DEPTH_LOG2-1:0]] <= 1'b0;
                end
            end

            if (flush) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if (lq_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        lq_entries[i].rvfi_stuff.commit <= '0;
                    end
                end

                for (integer unsigned j = 0; j < SQ_SIZE; j++) begin
                    if (sq_entries[j].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        // This SQ slot is being flushed — clear from all LQ masks
                        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                            lq_sq_dep_mask[i][j] <= 1'b0;
                        end
                    end
                end
            end

            // CDB wakeup
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                for (integer unsigned j = 0; j < unsigned'(CDB_NUM-1); j++) begin
                    if (cdb_rd_p_addr_i[j] == sq_entries[i].rs1_p_addr && sq_entries[i].rvfi_stuff.commit && cdb_valid[j] && !sq_entries[i].rs1_v) begin
                        sq_entries[i].rs1_v <= '1;
                        sq_entries[i].rvfi_stuff.rs1_data <= cdb_rd_data_i[j];
                    end
                    if (cdb_rd_p_addr_i[j] == sq_entries[i].rs2_p_addr && sq_entries[i].rvfi_stuff.commit && cdb_valid[j] && !sq_entries[i].rs2_v) begin
                        sq_entries[i].rs2_v <= '1;
                        sq_entries[i].rvfi_stuff.rs2_data <= cdb_rd_data_i[j];
                    end
                end
            end

            // Branch mask clear
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                sq_entries[i].br_mask <= sq_entries[i].br_mask & mask_clear;
            end

            // Store retire (tail advance)
            if (dcache_acc && !send_entry_type_latch && !dcache_pload_latch && sq_committed[sq_tail[RS_SQ_DEPTH_LOG2-1:0]]) begin
                sq_tail <= sq_tail + 1'b1;
                sq_entries[sq_tail[RS_SQ_DEPTH_LOG2-1:0]].rvfi_stuff.commit <= 1'b0;
            end

            // Insertion
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & sq_sel[s]) begin
                    sq_entries[rs_sq_entry_sel[s]].rvfi_stuff  <= dp_res_stage_reg[s].rvfi_stuff;
                    sq_entries[rs_sq_entry_sel[s]].fu_op       <= dp_res_stage_reg[s].fu_op;
                    sq_entries[rs_sq_entry_sel[s]].imm         <= dp_res_stage_reg[s].imm;
                    sq_entries[rs_sq_entry_sel[s]].rd_p_addr   <= dp_res_stage_reg[s].rd_p_addr;
                    sq_entries[rs_sq_entry_sel[s]].rs1_p_addr  <= dp_res_stage_reg[s].rs1_p_addr;
                    sq_entries[rs_sq_entry_sel[s]].rs2_p_addr  <= dp_res_stage_reg[s].rs2_p_addr;
                    sq_entries[rs_sq_entry_sel[s]].rs1_v       <= dp_res_stage_reg[s].rs1_v;
                    sq_entries[rs_sq_entry_sel[s]].rs2_v       <= dp_res_stage_reg[s].rs2_v;
                    sq_entries[rs_sq_entry_sel[s]].rob_addr    <= dp_res_stage_reg[s].rob_addr;
                    sq_entries[rs_sq_entry_sel[s]].br_mask     <= dp_res_stage_reg[s].br_mask;
                end
            end

            // Head advance on insertion
            if (!dp_rs_stall && !flush) begin
                sq_head <= sq_head + (RS_SQ_DEPTH_LOG2+1)'(head_offset);
            end

            // Checkpoint
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (checkpoint[s]) begin
                    sq_head_checkpoint[checkpoint_addr[s][$clog2(BR_MASK_LEN)-1:0]] <= sq_offset[s];
                end
            end

            // Flush — last-write-wins overrides above
            if (flush) begin
                for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                    if (sq_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        sq_entries[i].rvfi_stuff.commit <= '0;
                    end
                end
                sq_head <= sq_head_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]];
            end
        end
    end

    //Store Forwarding kinda
    always_comb begin

    end

    ///////////////////////////////////
    ///////DCACHE Sending System///////
    ///////////////////////////////////

    always_ff @ (posedge clk) begin
        if (rst) begin
            dcache_waiting_for_acc  <= '0;
            dcache_addr_latch       <= '0;
            dcache_read_latch       <= '0;
            dcache_wmask_latch      <= '0;
            dcache_pload_latch      <= '0;
            dcache_wdata_latch      <= '0;
            send_entry_lq_sel_latch <= '0;
            send_entry_sq_sel_latch <= '0;
            send_entry_type_latch   <= '0;
            for (integer unsigned i = 0; i < SQ_SIZE; i++) sq_broadcasted[i] <= '0;

            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                req_valid[i] <= '0;
            end

            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                rs_sq_pload_valid[i] <= '0;
            end

        end else begin            
            if (dcache_acc | !dcache_waiting_for_acc) begin
                dcache_addr_latch   <= dcache_addr;
                dcache_read_latch   <= dcache_read;  
                dcache_wmask_latch  <= dcache_wmask; 
                dcache_pload_latch  <= dcache_pload;
                dcache_wdata_latch  <= dcache_wdata;
                send_entry_lq_sel_latch <= send_entry_lq_sel;
                send_entry_sq_sel_latch <= send_entry_sq_sel;
                send_entry_type_latch   <= send_entry_type;
            end
            
            if (send_entry_valid) begin
                dcache_waiting_for_acc <= '1;
            end else if (dcache_acc) begin
                dcache_waiting_for_acc <= '0;
            end

            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                if (lq_store_match[i]) req_valid[i] <= '0;
            end

            if (dcache_resp) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if (lq_addr[i][31:5] == dcache_raddr[31:5] & lq_addr_valid[i]) begin
                        req_valid[i] <= '1;
                    end
                end
            end

            if (dcache_acc) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if (lq_addr[i][31:5] == dcache_addr_latch[31:5] & lq_addr_valid[i]) begin
                        req_valid[i] <= '1;
                    end
                end
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & lq_sel[s]) begin        
                    req_valid [rs_lq_entry_sel[s]] <= '0;
                end
            end
            
            if (dcache_acc) begin
                for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                    if (sq_addr[i][31:5] == dcache_addr_latch[31:5] & sq_addr_valid[i]) begin
                        rs_sq_pload_valid[i] <= '1;
                    end
                end
            end
            
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & sq_sel[s]) begin
                    rs_sq_pload_valid[rs_sq_entry_sel[s]] <= '0;
                end
            end

            if (rs_evict_valid[FU_NUM-1]) begin
                sq_broadcasted[rs_sq_evict_sel] <= 1'b1;
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & sq_sel[s]) begin
                    sq_broadcasted[rs_sq_entry_sel[s]] <= '0;
                end
            end       
        end 
    end   
    
    always_comb begin
        send_entry_read = send_entry_valid & send_entry_type;
        send_entry_wmask = '0;
        send_entry_wdata = '0;
    
        if (send_entry_valid & !send_entry_type & !send_entry_pload) begin // Store Type
            unique case (sq_send_entry.fu_op)
                mem_op_sb: send_entry_wmask = 4'b0001 << sq_addr[send_entry_sq_sel][1:0];
                mem_op_sh: send_entry_wmask = 4'b0011 << sq_addr[send_entry_sq_sel][1:0];
                mem_op_sw: send_entry_wmask = 4'b1111;
                default  : ;
            endcase
            unique case (sq_send_entry.fu_op)
                mem_op_sb: send_entry_wdata[8  * sq_addr[send_entry_sq_sel][1:0] +: 8 ] = sq_send_entry.rvfi_stuff.rs2_data[7:0];
                mem_op_sh: send_entry_wdata[16 * sq_addr[send_entry_sq_sel][1]   +: 16] = sq_send_entry.rvfi_stuff.rs2_data[15:0];
                mem_op_sw: send_entry_wdata = sq_send_entry.rvfi_stuff.rs2_data;
                default  : ;
            endcase
        end 
        
        dcache_addr   = '0;
        dcache_read   = '0;
        dcache_wmask  = '0;
        dcache_wdata  = '0;
        dcache_pload  = '0;
        
        if ((dcache_acc | !dcache_waiting_for_acc) & send_entry_valid) begin
            dcache_addr   = send_entry_type ? lq_addr[send_entry_lq_sel] : sq_addr[send_entry_sq_sel];
            dcache_read   = send_entry_read;
            dcache_wmask  = send_entry_wmask;
            dcache_wdata  = send_entry_wdata;
            dcache_pload  = send_entry_pload;
        end else if (!dcache_acc & dcache_waiting_for_acc) begin
            dcache_addr   = dcache_addr_latch;
            dcache_read   = dcache_read_latch;
            dcache_wmask  = dcache_wmask_latch;
            dcache_wdata  = dcache_wdata_latch;
            dcache_pload  = dcache_pload_latch;
        end
    end

    ///////////////////////////////////
    //////DCACHE Receiving System//////
    ///////////////////////////////////


    always_ff @ (posedge clk) begin
        if (rst) begin
            for(integer unsigned i = 0; i < LQ_SIZE; i++) begin
                resp_valid[i] <= '0;
            end
        end else begin

            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                if (lq_store_match[i]) resp_valid[i] <= '0;
            end

            if (dcache_resp) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if (lq_addr[i][31:5] == dcache_raddr[31:5] & lq_addr_valid[i]) begin
                        resp_valid[i] <= '1;
                    end
                end
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & lq_sel[s]) begin
                    resp_valid[rs_lq_entry_sel[s]] <= '0;
                end
            end
        end
    end
    
    always_comb begin
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            dcache_decoded_data[i] = dcache_rdata[32*lq_addr[i][4:2] +: 32];

            unique case (lq_entries[i].fu_op)
                mem_op_lb  : dcache_decoded_data[i] = {{24{dcache_decoded_data[i][ 7+ 8*lq_addr[i][1:0]]}}, dcache_decoded_data[i][8 *lq_addr[i][1:0] +: 8 ]};
                mem_op_lbu : dcache_decoded_data[i] = {{24{1'b0}}                                         , dcache_decoded_data[i][8 *lq_addr[i][1:0] +: 8 ]};
                mem_op_lh  : dcache_decoded_data[i] = {{16{dcache_decoded_data[i][15+16*lq_addr[i][1]  ]}}, dcache_decoded_data[i][16*lq_addr[i][1]   +: 16]};
                mem_op_lhu : dcache_decoded_data[i] = {{16{1'b0}}                                         , dcache_decoded_data[i][16*lq_addr[i][1]   +: 16]};
                mem_op_lw  : dcache_decoded_data[i] = dcache_decoded_data[i];
                default    : dcache_decoded_data[i] = dcache_decoded_data[i];
            endcase
        end
    end

    ///////////////////////////////////
    ///////////Commit System///////////
    ///////////////////////////////////

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                sq_committed[i] <= '0;
            end
        end else begin
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                if (sq_entries[i].rvfi_stuff.commit) begin
                    if (rob_tail_next >= rob_tail) begin
                        if (sq_entries[i].rob_addr >= rob_tail && sq_entries[i].rob_addr < rob_tail_next) begin
                            sq_committed[i] <= 1'b1;
                        end
                    end else begin
                        if (sq_entries[i].rob_addr >= rob_tail || sq_entries[i].rob_addr < rob_tail_next) begin
                            sq_committed[i] <= 1'b1;
                        end
                    end
                end
            end

            if (dcache_acc && !send_entry_type_latch && !dcache_pload_latch) begin
                sq_committed[sq_tail[RS_SQ_DEPTH_LOG2-1:0]] <= 1'b0;
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & sq_sel[s]) begin
                    sq_committed[rs_sq_entry_sel[s]] <= 1'b0;
                end 
            end
        end
    end

    logic [SQ_SIZE-1:0] sq_addr_match    [LQ_SIZE];
    logic [SQ_SIZE-1:0] sq_commit_vec;
    logic [SQ_SIZE-1:0] sq_addr_valid_vec;
    logic [3:0] sq_byte_mask [SQ_SIZE];
    logic [3:0] lq_byte_mask [LQ_SIZE];

    always_comb begin
        for (integer unsigned j = 0; j < SQ_SIZE; j++) begin
            sq_commit_vec[j]     = sq_entries[j].rvfi_stuff.commit;
            sq_addr_valid_vec[j] = sq_addr_valid[j];

            unique case (sq_entries[j].fu_op)
                mem_op_sb: sq_byte_mask[j] = 4'b0001 << sq_addr[j][1:0];
                mem_op_sh: sq_byte_mask[j] = 4'b0011 << sq_addr[j][1:0];
                mem_op_sw: sq_byte_mask[j] = 4'b1111;
                default:   sq_byte_mask[j] = 4'b1111;
            endcase
        end

        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            unique case (lq_entries[i].fu_op)
                mem_op_lb, mem_op_lbu: lq_byte_mask[i] = 4'b0001 << lq_addr[i][1:0];
                mem_op_lh, mem_op_lhu: lq_byte_mask[i] = 4'b0011 << lq_addr[i][1:0];
                mem_op_lw:             lq_byte_mask[i] = 4'b1111;
                default:               lq_byte_mask[i] = 4'b1111;
            endcase
        end

        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            for (integer unsigned j = 0; j < SQ_SIZE; j++) begin
                sq_addr_match[i][j] = sq_addr_valid_vec[j] & sq_commit_vec[j]
                    & (sq_addr[j][31:2] == lq_addr[i][31:2])
                    & |(sq_byte_mask[j] & lq_byte_mask[i]);  // byte overlap required
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 0; i < LQ_SIZE; i++)
                lq_store_match[i] <= '0;
        end else begin
            for (integer unsigned i = 0; i < LQ_SIZE; i++)
                lq_store_match[i] <= |(lq_sq_dep_mask[i] & sq_addr_match[i]);

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & lq_sel[s])
                    lq_store_match[rs_lq_entry_sel[s]] <= '0;
            end
        end
    end

    always_comb begin
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            // Older SQ slot blocks eviction if address unknown OR committed match
            lq_evictable[i] = ~|(lq_sq_dep_mask[i] & sq_commit_vec & (~sq_addr_valid_vec | sq_addr_match[i]));
        end
    end

    ///////////////////////////////////
    /////////Sending Selection/////////
    ///////////////////////////////////

    // lq_entry_sendable now uses REGISTERED lq_store_match — no LQ×SQ chain
    // on the critical path to dcache_addr.

    logic lq_send_found;
    logic any_lq_sendable;
    always_comb begin
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            lq_entry_sendable[i] = '0;
            if (lq_entries[i].rvfi_stuff.commit && lq_addr_valid[i] && !req_valid[i] && !lq_store_match[i]) begin
                lq_entry_sendable[i] = '1; 
            end
        end

        if (dcache_waiting_for_acc & send_entry_type_latch) begin
            lq_entry_sendable[send_entry_lq_sel_latch] = '0;
        end

        any_lq_sendable = '0;
        for (integer unsigned i = 0; i < LQ_SIZE; i++)
            any_lq_sendable = any_lq_sendable | lq_entry_sendable[i];

        for(integer unsigned i = 0; i < SQ_SIZE; i++) begin
            sq_entry_ploadable[i] = sq_entries[i].rvfi_stuff.commit & sq_addr_valid[i] & !dcache_waiting_for_acc & !rs_sq_pload_valid[i];
        end

        if (dcache_waiting_for_acc & !send_entry_type_latch & dcache_pload_latch) begin
            sq_entry_ploadable[send_entry_sq_sel_latch] = '0;
        end

        send_entry_lq_sel = '0;
        lq_send_found = '0;
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            if (lq_entry_sendable[i] && (!dcache_waiting_for_acc | dcache_acc) && !lq_send_found) begin
                send_entry_lq_sel = (RS_LQ_DEPTH_LOG2)'(i);
                lq_send_found = '1;
            end
        end

        sq_send_idx   = sq_tail[RS_SQ_DEPTH_LOG2-1:0];
        sq_send_entry = sq_entries[sq_send_idx];

        sq_entry_sendable = sq_committed[sq_send_idx] & sq_addr_valid[sq_send_idx] & (!dcache_waiting_for_acc | dcache_acc) & !any_lq_sendable & !(dcache_acc & !send_entry_type_latch & !dcache_pload_latch);

        send_entry_pload = '0;
        send_entry_sq_sel = '0;
        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin 
            if (sq_entry_ploadable[i] && (!dcache_waiting_for_acc | dcache_acc) && !send_entry_pload) begin 
                send_entry_pload = !any_lq_sendable & !sq_entry_sendable;
                send_entry_sq_sel = (RS_SQ_DEPTH_LOG2)'(i);
            end
        end

        if (sq_entry_sendable) begin
            send_entry_sq_sel = sq_send_idx;
            send_entry_pload = '0;
        end

        send_entry_valid = any_lq_sendable | send_entry_pload | sq_entry_sendable;
        send_entry_type = any_lq_sendable;
    end

    ///////////////////////////////////
    //////Addr Calculation System//////
    ///////////////////////////////////

    logic [31:0] lq_base    [LQ_SIZE];
    logic        lq_wakeup  [LQ_SIZE];
    logic [31:0] sq_base    [SQ_SIZE];
    logic        sq_wakeup  [SQ_SIZE];
    always_comb begin
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            lq_base  [i] = lq_entries[i].rvfi_stuff.rs1_data;
            lq_wakeup[i] = 1'b0;
            for (integer unsigned j = 0; j < unsigned'(CDB_NUM-1); j++) begin
                if (cdb_valid[j] && cdb_rd_p_addr_i[j] == lq_entries[i].rs1_p_addr && !lq_entries[i].rs1_v) begin
                    lq_base  [i] = cdb_rd_data_i[j];
                    lq_wakeup[i] = 1'b1;
                end
            end
        end
        for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
            sq_base  [i] = sq_entries[i].rvfi_stuff.rs1_data;
            sq_wakeup[i] = 1'b0;
            for (integer unsigned j = 0; j < unsigned'(CDB_NUM-1); j++) begin
                if (cdb_valid[j] && cdb_rd_p_addr_i[j] == sq_entries[i].rs1_p_addr && !sq_entries[i].rs1_v) begin
                    sq_base  [i] = cdb_rd_data_i[j];
                    sq_wakeup[i] = 1'b1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                lq_addr[i] <= '0;
                lq_addr_valid[i] <= '0;
            end
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                sq_addr[i] <= '0;
                sq_addr_valid[i] <= '0;
            end
        end else begin
            // LQ address computation
            for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                if (lq_entries[i].rvfi_stuff.commit && !lq_addr_valid[i] && (lq_wakeup[i] | lq_entries[i].rs1_v)) begin
                    lq_addr[i]       <= lq_base[i] + lq_entries[i].imm;
                    lq_addr_valid[i] <= 1'b1;
                end
            end

            // SQ address computation
            for (integer unsigned i = 0; i < SQ_SIZE; i++) begin
                if (sq_entries[i].rvfi_stuff.commit && !sq_addr_valid[i] && (sq_wakeup[i] | sq_entries[i].rs1_v)) begin
                    sq_addr[i]       <= sq_base[i] + sq_entries[i].imm;
                    sq_addr_valid[i] <= 1'b1;
                end
            end

            // Insertion
            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & lq_sel[s]) begin
                    lq_addr_valid[rs_lq_entry_sel[s]] <= '0;
                end
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush & sq_sel[s]) begin
                    sq_addr_valid[rs_sq_entry_sel[s]] <= '0;
                end
            end
        end
    end

    ///////////////////////////////////
    //////////RS Entry System//////////
    ///////////////////////////////////
    logic rs_lq_entry_claimed [LQ_SIZE];
    
    always_comb begin
        for (integer unsigned i= 0; i < LQ_SIZE; i++) begin
            rs_lq_entry_claimed[i] = '0;
        end
        head_offset = '0;
        
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            rs_lq_entry_sel[s] = '0;
            rs_sq_entry_sel[s] = (RS_SQ_DEPTH_LOG2)'(sq_head + head_offset);
            sq_offset[s] = sq_head + head_offset;
            rs_entry_valid[s]  = '0;

            if (lq_sel[s]) begin
                for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
                    if (!lq_entries[i].rvfi_stuff.commit && !rs_lq_entry_claimed[i] && !rs_entry_valid[s]) begin
                        rs_lq_entry_sel[s] = RS_LQ_DEPTH_LOG2'(i);
                        rs_lq_entry_claimed[i]     = '1;
                        rs_entry_valid[s]          = '1;
                    end 
                end
            end else if (sq_sel[s]) begin
                rs_entry_valid[s]  = '1;
                head_offset = head_offset + 1'b1;
            end
        end

        rs_lq_empty_count = '0;
        for (integer unsigned i = 0; i < LQ_SIZE; i++) begin
            if (!lq_entries[i].rvfi_stuff.commit) rs_lq_empty_count = rs_lq_empty_count + 1'b1;
        end

        rs_sq_empty_count = (RS_SQ_DEPTH_LOG2+1)'(unsigned'(SQ_SIZE)) - (sq_head - sq_tail);
    end

    ///////////////////////////////////
    ////////RS CDB Evict System////////
    ///////////////////////////////////

    // CDB port allocation:
    //   Ports 0 .. FU_NUM-2  →  loads only
    //   Port  FU_NUM-1       →  stores only

    logic lq_evict_claimed [LQ_SIZE];
    logic sq_evict_claimed [SQ_SIZE];

    always_comb begin
        for (integer unsigned i = 0; i < LQ_SIZE; i++) lq_evict_claimed[i] = '0;
        for (integer unsigned i = 0; i < SQ_SIZE; i++) sq_evict_claimed[i] = '0;

        for (integer unsigned f = 0; f < unsigned'(FU_NUM-1); f++) begin
            rs_lq_evict_sel[f] = '0;
        end
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs_evict_valid[f]  = '0;
        end
        rs_sq_evict_sel = '0;

        // ---- Load CDB ports: 0 .. FU_NUM-2 ----
        for (integer unsigned f = 0; f < unsigned'(FU_NUM - 1); f++) begin

            for (integer unsigned j = 0; j < LQ_SIZE; j++) begin
                if (lq_entries[j].rvfi_stuff.commit && resp_valid[j]
                    && lq_evictable[j] && lq_addr_valid[j]
                    && !lq_evict_claimed[j] && !rs_evict_valid[f]) begin
                    rs_lq_evict_sel[f]  = RS_LQ_DEPTH_LOG2'(j);
                    rs_evict_valid[f]   = '1;
                    lq_evict_claimed[j] = '1;
                end
            end
        end

        // ---- Store CDB port: FU_NUM-1 ----

        for (integer unsigned j = 0; j < SQ_SIZE; j++) begin
            if (sq_entries[j].rvfi_stuff.commit
                && sq_addr_valid[j] && sq_entries[j].rs2_v
                && !sq_broadcasted[j] && !sq_evict_claimed[j]
                && !rs_evict_valid[FU_NUM-1]) begin
                rs_sq_evict_sel            = RS_SQ_DEPTH_LOG2'(j);
                rs_evict_valid[FU_NUM-1]   = '1;
                sq_evict_claimed[j]        = '1;
            end
        end
    end

    ///////////////////////////////////
    ///////CDB Broadcast Assigns///////
    ///////////////////////////////////

    rs_mem_reg_t rs_evict[FU_NUM];

    logic [3:0]  evict_rmask [FU_NUM];
    logic [3:0]  evict_wmask;
    logic [31:0] evict_addr  [FU_NUM];
    logic [31:0] evict_wdata;

    always_comb begin
        // ---- Load CDB ports: 0 .. FU_NUM-2 ----
        for (integer unsigned f = 0; f < unsigned'(FU_NUM - 1); f++) begin
            evict_rmask[f] = 4'b1111;
            rs_evict[f]    = lq_entries[rs_lq_evict_sel[f]];
            evict_addr[f]  = lq_addr[rs_lq_evict_sel[f]];

            unique case (rs_evict[f].fu_op)
                mem_op_lb, mem_op_lbu : evict_rmask[f] = 4'b0001 << evict_addr[f][1:0];
                mem_op_lh, mem_op_lhu : evict_rmask[f] = 4'b0011 << evict_addr[f][1:0];
                mem_op_lw             : evict_rmask[f] = 4'b1111;
                default               : evict_rmask[f] = 4'b1111;
            endcase

            cdb_rvfi_stuff_pre[f]            = rs_evict[f].rvfi_stuff;
            cdb_rvfi_stuff_pre[f].commit     = rs_evict[f].rvfi_stuff.commit & rs_evict_valid[f];
            cdb_rvfi_stuff_pre[f].dmem_addr  = evict_addr[f];
            cdb_rvfi_stuff_pre[f].dmem_rmask = evict_rmask[f];
            cdb_rvfi_stuff_pre[f].dmem_rdata = rs_evict[f].rvfi_stuff.dmem_rdata;
            cdb_rvfi_stuff_pre[f].dmem_wmask = '0;
            cdb_rvfi_stuff_pre[f].dmem_wdata = '0;
            cdb_rd_p_addr_o_pre[f]           = rs_evict[f].rd_p_addr;
            cdb_rob_addr_pre[f]              = rs_evict[f].rob_addr;
        end

        // ---- Store CDB port: FU_NUM-1 ---
        rs_evict[FU_NUM-1]   = sq_entries[rs_sq_evict_sel];
        evict_addr[FU_NUM-1] = sq_addr[rs_sq_evict_sel];
        evict_wmask = 4'b1111;
        evict_wdata = rs_evict[FU_NUM-1].rvfi_stuff.rs2_data;

        unique case (rs_evict[FU_NUM-1].fu_op)
            mem_op_sb : evict_wmask = 4'b0001 << evict_addr[FU_NUM-1][1:0];
            mem_op_sh : evict_wmask = 4'b0011 << evict_addr[FU_NUM-1][1:0];
            mem_op_sw : evict_wmask = 4'b1111;
            default   : evict_wmask = 4'b1111;
        endcase

        unique case (rs_evict[FU_NUM-1].fu_op)
            mem_op_sb : evict_wdata[8  * evict_addr[FU_NUM-1][1:0] +: 8 ] = rs_evict[FU_NUM-1].rvfi_stuff.rs2_data[7:0];
            mem_op_sh : evict_wdata[16 * evict_addr[FU_NUM-1][1]   +: 16] = rs_evict[FU_NUM-1].rvfi_stuff.rs2_data[15:0];
            mem_op_sw : evict_wdata = rs_evict[FU_NUM-1].rvfi_stuff.rs2_data;
            default   : evict_wdata = rs_evict[FU_NUM-1].rvfi_stuff.rs2_data;
        endcase

        cdb_rvfi_stuff[FU_NUM-1]            = rs_evict[FU_NUM-1].rvfi_stuff;
        cdb_rvfi_stuff[FU_NUM-1].commit     = rs_evict[FU_NUM-1].rvfi_stuff.commit & rs_evict_valid[FU_NUM-1];
        cdb_rvfi_stuff[FU_NUM-1].dmem_addr  = evict_addr[FU_NUM-1];
        cdb_rvfi_stuff[FU_NUM-1].dmem_rmask = '0;
        cdb_rvfi_stuff[FU_NUM-1].dmem_rdata = '0;
        cdb_rvfi_stuff[FU_NUM-1].dmem_wmask = evict_wmask;
        cdb_rvfi_stuff[FU_NUM-1].dmem_wdata = evict_wdata;
        cdb_rd_p_addr_o[FU_NUM-1]           = rs_evict[FU_NUM-1].rd_p_addr;
        cdb_rob_addr[FU_NUM-1]              = rs_evict[FU_NUM-1].rob_addr;

    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned f = 0; f < unsigned'(FU_NUM-1); f++) begin
                cdb_rvfi_stuff[f]  <= '0;
                cdb_rd_p_addr_o[f] <= '0;
                cdb_rob_addr[f]    <= '0;
            end
        end else begin
            for (integer unsigned f = 0; f < unsigned'(FU_NUM-1); f++) begin
                cdb_rvfi_stuff[f]  <= cdb_rvfi_stuff_pre[f];
                cdb_rd_p_addr_o[f] <= cdb_rd_p_addr_o_pre[f];
                cdb_rob_addr[f]    <= cdb_rob_addr_pre[f];
            end
        end
    end

endmodule
