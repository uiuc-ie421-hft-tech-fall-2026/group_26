/*
    MODULE DESCRIPTION
    REORDER BUFFER

    TODO:
    - MAKE COMMIT SUPERSCALAR
    - ADJUST ROB TO HAVE PARTIAL COMMITS
*/

module rob 
import params::*;
import rv32im_types::*;
#(

)(
    input logic clk,
    input logic rst,

    //From Dispatch
    input logic [BACKEND_WIDTH-1:0] dp_rob_insert,

    //To Dispatch
    output logic [ROB_DEPTH_LOG2:0] rob_dp_addr [BACKEND_WIDTH],
    input logic dp_rs_stall,

    //Backpressure
    output logic rob_bp, 

    //From each CBD
    input logic                      cdb_valid         [CDB_NUM],
    input logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr     [CDB_NUM],      
    input logic [ROB_DEPTH_LOG2:0]   cdb_rob_addr      [CDB_NUM],
    input cdb_rob_stage_reg_t        cdb_rob_stage_reg [CDB_NUM],

    //Specifically from branch cdb
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,
    input logic cdb_br_is_br,
    input logic cdb_br_is_jalr,

    //Dispatch ROB stage reg
    input dp_rob_stage_reg_t dp_rob_stage_reg[BACKEND_WIDTH],

    //Output to RRF
    output   logic [4:0] rrf_rd_addr [COMMIT_WIDTH],
    output   logic [PRF_DEPTH_LOG2-1:0] rrf_rd_data [COMMIT_WIDTH],
    output   logic rrf_regf_we [COMMIT_WIDTH],

    //Output to branch mask
    output   logic mask_commit[COMMIT_WIDTH],
    output   logic [BR_MASK_LEN-1:0] mask_clear,

    //Output to LSQ
    output logic [ROB_DEPTH_LOG2:0]       rob_tail,
    output logic [ROB_DEPTH_LOG2:0]       rob_tail_next
);

    localparam SIZE = 1 << ROB_DEPTH_LOG2;
    localparam BP_THRESHOLD = (ROB_DEPTH_LOG2+1)'(SIZE - BACKEND_WIDTH);

    //Commit when rob_array[tail].rvfi_stuff.commit = 1
    logic [PRF_DEPTH_LOG2-1:0] rob_rd_p_addr [SIZE];

    monitor_struct_t rob_array [SIZE];
    monitor_struct_t next_commit [COMMIT_WIDTH];                //Next commit
    logic [$clog2(COMMIT_WIDTH)+1:0] next_commit_count;      //How many we can commit
    logic [$clog2(BACKEND_WIDTH):0] alloc_offset;        //Use to determine rob_addr

    logic [ROB_DEPTH_LOG2:0] head, head_next; // Head points to the most recent entry
    logic [ROB_DEPTH_LOG2:0] tail, tail_next; // Tail points to the last committed entry
    logic [ROB_DEPTH_LOG2:0] count;

    logic mask_requested [SIZE];
    logic [$clog2(BR_MASK_LEN)-1:0] mask_addr [SIZE];
    
    logic can_commit;

    assign rob_tail = tail;
    assign rob_tail_next = tail_next;
    
    always_comb begin
        next_commit_count = '0;        
        can_commit = '1;
        mask_clear = '1;
        for (integer unsigned c = 0; c < COMMIT_WIDTH; c++) begin
            
            next_commit[c] = rob_array[(ROB_DEPTH_LOG2)'(tail+c)];
            next_commit[c].commit = next_commit[c].commit & ((ROB_DEPTH_LOG2+1)'(c) < count) & can_commit;
            can_commit = can_commit & next_commit[c].commit;
            next_commit_count = next_commit_count + can_commit;
            mask_commit[c] = '0;
            
            if (next_commit[c].commit & (mask_requested[(ROB_DEPTH_LOG2)'(tail+c)])) begin
                mask_commit[c] = '1;
            end

            if (mask_commit[c]) begin
                mask_clear[mask_addr[(ROB_DEPTH_LOG2)'(tail+c)]] = '0;
            end
        end
    end  

    //ROB is full
    assign count = (head - tail);
    assign rob_bp = count >= (ROB_DEPTH_LOG2+1)'(BP_THRESHOLD);

    always_ff @(posedge clk) begin
        if (rst) begin
            head <= '0;
            tail <= '0;
            for (integer unsigned i = 0; i < SIZE; i++) begin
                rob_rd_p_addr  [i]   <= '0;
                rob_array      [i]   <= '0;
                mask_requested [i]   <= '0;
                mask_addr      [i]   <= '0;
            end
        
        end else begin
            //Writing to ROB
            for (integer unsigned c = 0; c < CDB_NUM; c++) begin
                //Specifically for address 0, since reset sets valid to 0 and rob_dp_addr to 0
                //Need to make sure that it doesnt overwrite a non-committed valid instruction
                //Reservation Stations need to set addr to 0
                if(cdb_valid[c])begin
                    rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].commit   <= '1;
                    rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].rs1_data  <= cdb_rob_stage_reg[c].rvfi_stuff.rs1_data;
                    rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].rs2_data  <= cdb_rob_stage_reg[c].rvfi_stuff.rs2_data;
                    rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].rd_data  <= cdb_rob_stage_reg[c].rvfi_stuff.rd_data;

                    if (c < $unsigned(FU_ALU_NUM + FU_MULDIV_NUM)) begin end
                    else if (c < $unsigned(FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1)) begin
                        // Load ports — write dmem fields
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_addr  <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_addr;
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_rmask <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_rmask;
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_wmask <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_wmask;
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_rdata <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_rdata;
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_wdata <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_wdata;
                    end else if (c == $unsigned(FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1)) begin
                        // BR port — write pc_next
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].pc_next <= cdb_rob_stage_reg[c].rvfi_stuff.pc_next;
                    end else begin
                        // Store port (CDB_NUM-1) — write dmem fields
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_addr  <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_addr;
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_wmask <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_wmask;
                        rob_array[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]].dmem_wdata <= cdb_rob_stage_reg[c].rvfi_stuff.dmem_wdata;
                    end

                    rob_rd_p_addr[cdb_rob_addr[c][ROB_DEPTH_LOG2-1:0]] <= cdb_rd_p_addr[c];
                end
               
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                //This is fine since the first few instructions are always valid
                //i.e there is no case where inst[0] is invalid but inst[1++] is valid
                if (dp_rob_insert[s] & !dp_rs_stall) begin
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].commit     <= '0;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].order      <= dp_rob_stage_reg[s].rvfi_stuff.order;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].inst       <= dp_rob_stage_reg[s].rvfi_stuff.inst;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].rs1_addr   <= dp_rob_stage_reg[s].rvfi_stuff.rs1_addr;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].rs2_addr   <= dp_rob_stage_reg[s].rvfi_stuff.rs2_addr;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].regf_we    <= dp_rob_stage_reg[s].rvfi_stuff.regf_we;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].rd_addr    <= dp_rob_stage_reg[s].rvfi_stuff.rd_addr;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].pc         <= dp_rob_stage_reg[s].rvfi_stuff.pc;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].pc_next    <= dp_rob_stage_reg[s].rvfi_stuff.pc_next;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].dmem_rmask <= '0;
                    rob_array[(ROB_DEPTH_LOG2)'(head+s)].dmem_wmask <= '0;

                    mask_requested[(ROB_DEPTH_LOG2)'(head+s)] <= dp_rob_stage_reg[s].checkpoint;
                    mask_addr[(ROB_DEPTH_LOG2)'(head+s)] <= '0;
                end
            end

            if(cdb_valid[FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1])begin
                mask_requested[cdb_rob_addr[FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM -1][ROB_DEPTH_LOG2-1:0]] <= mask_requested[cdb_rob_addr[FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM -1][ROB_DEPTH_LOG2-1:0]] & (cdb_br_is_jalr | cdb_br_is_br);
                mask_addr[cdb_rob_addr[FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM -1][ROB_DEPTH_LOG2-1:0]] <= flush_addr[$clog2(BR_MASK_LEN)-1:0];
            end
                
            head <= head_next;
            
            //Commit
            //We can only commit if the previous commit is 1
            for (integer unsigned c = 0; c < COMMIT_WIDTH; c++) begin
                if (($clog2(COMMIT_WIDTH)+2)'(c) < next_commit_count) begin
                    rob_array[(ROB_DEPTH_LOG2)'(tail + c)].commit <= '0;
                    mask_requested[(ROB_DEPTH_LOG2)'(tail + c)] <= '0;
                    mask_addr[(ROB_DEPTH_LOG2)'(tail + c)] <= '0;
                end
            end
            tail <= tail_next;
        end
    end

    always_comb begin
        alloc_offset = '0;
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            rob_dp_addr[s] = '0;
            if (dp_rob_insert[s] & !dp_rs_stall & !flush) begin
                rob_dp_addr[s] = head + (ROB_DEPTH_LOG2+1)'(alloc_offset);
                alloc_offset = alloc_offset + 1'b1;
            end
        end

        for (integer unsigned c = 0; c < COMMIT_WIDTH; c++) begin
            rrf_rd_addr [c] = rob_array[(ROB_DEPTH_LOG2)'(tail + c)].rd_addr;
            rrf_rd_data [c] = rob_rd_p_addr[(ROB_DEPTH_LOG2)'(tail + c)];
            rrf_regf_we [c] = (($clog2(COMMIT_WIDTH)+2)'(c) < next_commit_count);
        end

        //By default, head_next should be how many we are allocating from dispatch
        //In case of flush, we set it to the cdb branch rob_addr + 1 (simulating as if we just dispatched it)
        head_next = head + (ROB_DEPTH_LOG2+1)'(alloc_offset);
        if (flush) begin
            head_next = cdb_rob_addr[FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM-1] + 1'b1;
        end
        tail_next = tail + next_commit_count;
    end
    
endmodule   


