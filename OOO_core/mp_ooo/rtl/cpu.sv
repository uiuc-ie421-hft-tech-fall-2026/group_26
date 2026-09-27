module cpu 
import rv32im_types::*;
import cache_types::*;
import params::*;
(
    input   logic               clk,
    input   logic               rst,

    output  logic   [31:0]                     dram_addr,
    output  logic                              dram_read,
    output  logic                              dram_write,
    output  logic   [DRAM_DATA_WIDTH-1:0]      dram_wdata,
    input   logic                              dram_ready,

    input   logic   [31:0]                     dram_raddr,
    input   logic   [DRAM_DATA_WIDTH-1:0]      dram_rdata,
    input   logic                              dram_rvalid
);   

    // Stage registers and next-state signals
    if1_if2_stage_reg_t   if1_if2_stage_reg[FRONTEND_WIDTH],  if1_if2_stage_reg_n[FRONTEND_WIDTH];
    if1_if2_pack_reg_t       if1_if2_pack_reg, if1_if2_pack_reg_n;
    if2_id_stage_reg_t   if2_id_stage_reg[BACKEND_WIDTH],    if2_id_stage_reg_n[FRONTEND_WIDTH];
    id_rn_stage_reg_t   id_rn_stage_reg[BACKEND_WIDTH],    id_rn_stage_reg_n[BACKEND_WIDTH];
    rn_dp_stage_reg_t   rn_dp_stage_reg[BACKEND_WIDTH],    rn_dp_stage_reg_n[BACKEND_WIDTH];
    dp_rob_stage_reg_t  dp_rob_stage_reg_n[BACKEND_WIDTH];
    dp_res_stage_reg_t  dp_res_bus[BACKEND_WIDTH];
    rs_fu_stage_reg_t   alu_rs_fu_stage_reg_n[FU_ALU_NUM];
    rs_fu_stage_reg_t   muldiv_rs_fu_stage_reg_n[FU_MULDIV_NUM];
    rs_fu_stage_reg_t   br_rs_fu_stage_reg_n[FU_BRANCH_NUM];

    cdb_rob_stage_reg_t cdb_rob_stage_reg_n[CDB_NUM];

    //Fetch - ICACHE Signals
    logic   [31:0]              imem_addr;    
    logic                       imem_read;         

    logic   [FETCH_WIDTH-1:0]   imem_rdata;
    logic                       imem_resp;
    logic                       imem_busy;
    logic                       imem_interrupt;

    //Arbiter - Adapter Signals
    logic   [31:0]                  adapter_addr;
    logic                           adapter_read;
    logic                           adapter_write;
    logic   [CACHE_LINE_SIZE-1:0]   adapter_rdata;
    logic   [CACHE_LINE_SIZE-1:0]   adapter_wdata; 
    logic                           adapter_acc;
    logic                           adapter_resp;
    logic   [31:0]                  adapter_raddr;

    //ICACHE -  Adapter Signals
    logic   [31:0]  icache_addr;
    logic           icache_read;
    logic           icache_acc;
    logic           icache_prio;

    //DCACHE - Adapter Signals
    logic   [31:0]                  dcache_addr;
    logic                           dcache_read;
    logic                           dcache_write;
    logic   [CACHE_LINE_SIZE-1:0]   dcache_wdata;
    logic                           dcache_acc;

    //Adapter - Cachebus Signals
    logic                         cachebus_resp;
    logic   [CACHE_LINE_SIZE-1:0] cachebus_rdata;
    logic   [31:0]                cachebus_raddr;

    //DCACHE - ICACHE Signals
    logic dram_dcache_match;

    //FETCH - GSHARE Signals
    logic [31:0] if1_pred_pc;        
    logic pred_req;

    //Fetch2 - RAS Signals
    logic ras_empty;
    logic [31:0] ras_dst;
    logic ras_pop;
    logic ras_push;
    logic [31:0] ras_pcp4;
    logic [$clog2(FRONTEND_WIDTH)-1:0] if2_earliest_jump;

    //Fetch2 - Fetch1 Signals
    logic [31:0] if2_if1_dst; // goes to the i-cache
    logic [63:0] if2_if1_ord;
    logic if2_jump;

    //Fetch2 - Branch Mask Unit Signals
    logic [BR_MASK_LEN-1:0] br_mask[FRONTEND_WIDTH];
    logic [FRONTEND_WIDTH-1:0] br_mask_req;
    logic [$clog2(BR_MASK_LEN):0] br_mask_addr[FRONTEND_WIDTH];

    //GSHARE - FETCH2 Signals
    logic [1:0]                pht_counter;
    logic [PHT_DEPTH_LOG2-1:0] pht_index;

    //Fetch2 - Instruction Queue Signals
    logic [FRONTEND_WIDTH-1:0] iq_queue;

    //Rename - Freelist signals
    logic [BACKEND_WIDTH-1:0] rn_fl_req;
    logic [PRF_DEPTH_LOG2-1:0] fl_rn_rd_p_addr [BACKEND_WIDTH];
    logic fl_rn_empty;

    //Rename - RAT signals
    logic [4:0] rn_rat_rs1_addr[BACKEND_WIDTH];
    logic [4:0] rn_rat_rs2_addr[BACKEND_WIDTH];
    logic [4:0] rn_rat_rd_addr[BACKEND_WIDTH];
    logic rn_rat_rd_rat_we[BACKEND_WIDTH];
    logic [PRF_DEPTH_LOG2-1:0] rat_rn_rs1_p_addr[BACKEND_WIDTH];
    logic [PRF_DEPTH_LOG2-1:0] rat_rn_rs2_p_addr[BACKEND_WIDTH];

    //Rename Checkpointing Signal
    logic checkpoint [BACKEND_WIDTH];
    logic [$clog2(BR_MASK_LEN):0] checkpoint_addr [BACKEND_WIDTH];
    
    //Dispatch - ROB signals
    logic [BACKEND_WIDTH-1:0] dp_rob_insert;
    logic [ROB_DEPTH_LOG2:0] rob_dp_addr [BACKEND_WIDTH];

    //Dispatch - PRF Signals
    logic [PRF_DEPTH_LOG2-1:0] dp_prf_rs1_vr_addr[BACKEND_WIDTH];
    logic [PRF_DEPTH_LOG2-1:0] dp_prf_rs2_vr_addr[BACKEND_WIDTH];
    logic [31:0]               prf_dp_rs1_data   [BACKEND_WIDTH];
    logic [31:0]               prf_dp_rs2_data  [BACKEND_WIDTH];
    logic prf_dp_rs1_vr[BACKEND_WIDTH];
    logic prf_dp_rs2_vr[BACKEND_WIDTH];

    //Dispatch - RS signals
    logic [BACKEND_WIDTH-1:0] rs_alu_sel;
    logic [BACKEND_WIDTH-1:0] rs_br_sel;
    logic [BACKEND_WIDTH-1:0] rs_muldiv_sel;
    logic [BACKEND_WIDTH-1:0] rs_lq_sel;
    logic [BACKEND_WIDTH-1:0] rs_sq_sel;


    //RS_ALU - FU_ALU signals
    logic [PRF_DEPTH_LOG2-1:0] rs_alu_rs1_p_addr[FU_ALU_NUM];
    logic [PRF_DEPTH_LOG2-1:0] rs_alu_rs2_p_addr[FU_ALU_NUM];
    logic [31:0] rs_alu_rs1_data[FU_ALU_NUM];
    logic [31:0] rs_alu_rs2_data[FU_ALU_NUM];
    logic [31:0] fu_alu_out[FU_ALU_NUM];

    //FU_ALU - CDB Signals
    monitor_struct_t            alu_rvfi_stuff [FU_ALU_NUM];
    logic [PRF_DEPTH_LOG2-1:0]  alu_rd_p_addr [FU_ALU_NUM];
    logic [ROB_DEPTH_LOG2:0]    alu_rob_addr [FU_ALU_NUM];
    logic alu_fwd_valid[FU_ALU_NUM];
    logic [PRF_DEPTH_LOG2-1:0] alu_fwd_p_addr[FU_ALU_NUM];


    //RS_MULDIV - FU_MULDIV Signals
    logic [PRF_DEPTH_LOG2-1:0] rs_muldiv_rs1_p_addr[FU_MULDIV_NUM];
    logic [PRF_DEPTH_LOG2-1:0] rs_muldiv_rs2_p_addr[FU_MULDIV_NUM];
    logic [31:0] rs_muldiv_rs1_data[FU_MULDIV_NUM];
    logic [31:0] rs_muldiv_rs2_data[FU_MULDIV_NUM];
    logic [31:0] fu_muldiv_out[FU_MULDIV_NUM];

    //FU_MULDIV - CDB Signals 
    monitor_struct_t           mul_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] mul_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0] mul_rob_addr;


    monitor_struct_t           div_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] div_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0] div_rob_addr;

    monitor_struct_t           bypass_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] bypass_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0]   bypass_rob_addr;
    logic                      bypass [FU_MULDIV_NUM];
    //RS_BR - FU_BR Signals
    logic [PRF_DEPTH_LOG2-1:0] rs_br_rs1_p_addr[FU_BRANCH_NUM];
    logic [PRF_DEPTH_LOG2-1:0] rs_br_rs2_p_addr[FU_BRANCH_NUM];
    logic [31:0] rs_br_rs1_data[FU_BRANCH_NUM];
    logic [31:0] rs_br_rs2_data[FU_BRANCH_NUM];
    logic [31:0] fu_br_out;

    //FU_BR - ROB Signals
    logic cdb_br_is_br;
    logic cdb_br_is_jalr;
    logic br_res;

    monitor_struct_t           br_rvfi_stuff;
    logic [PRF_DEPTH_LOG2-1:0] br_rd_p_addr;
    logic [ROB_DEPTH_LOG2:0]   br_rob_addr;


    logic [1:0]                br_pht_counter;
    logic [PHT_DEPTH_LOG2-1:0] br_pht_index;

    logic   [31:0]                  lsq_addr;
    logic                           lsq_read;
    logic   [3:0]                   lsq_wmask;
    logic                           lsq_pload;
    logic   [CACHE_LINE_SIZE-1:0]   lsq_rdata;
    logic   [31:0]                  lsq_wdata;
    logic   [$clog2(DCACHE_NUM_MSHR)-1:0]  lsq_req_id;

    logic                           dmem_acc;
    logic                           dmem_resp;
    logic   [31:0]                  dmem_raddr;

    // RS MEM - CDB Signals
    monitor_struct_t            mem_rvfi_stuff[FU_MEM_NUM];
    logic [PRF_DEPTH_LOG2-1:0]  mem_rd_p_addr[FU_MEM_NUM];
    logic [ROB_DEPTH_LOG2:0]    mem_rob_addr[FU_MEM_NUM];

    
    //PRF Signals
    logic                        prf_regf_we[CDB_NUM-1];
    logic   [PRF_DEPTH_LOG2-1:0] prf_rd_addr[CDB_NUM-1];
    logic   [31:0]               prf_rd_data[CDB_NUM-1];
    logic   [PRF_DEPTH_LOG2-1:0] prf_rs1_addr[TOTAL_RS1_NUM];  
    logic   [PRF_DEPTH_LOG2-1:0] prf_rs2_addr[TOTAL_RS2_NUM];
    logic   [31:0]               prf_rs1_data[TOTAL_RS1_NUM]; 
    logic   [31:0]               prf_rs2_data[TOTAL_RS2_NUM];

    //Flush Signals
    logic flush;
    logic [$clog2(BR_MASK_LEN):0] flush_addr;
    logic [BR_MASK_LEN-1:0] flush_mask;
    logic [31:0] flush_target;
    logic [63:0] flush_ord;

    // CDB Port Layout:
    //   [0,                                          FU_ALU_NUM)                          → ALU
    //   [FU_ALU_NUM,                                 FU_ALU_NUM + FU_MULDIV_NUM)          → MULDIV
    //   [FU_ALU_NUM + FU_MULDIV_NUM,                 FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1) → MEM LOADS
    //   FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1                                      → BR
    //   FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM      (= CDB_NUM - 1)                     → MEM STORE

    monitor_struct_t           muldiv_rvfi_stuff_r;
    logic [PRF_DEPTH_LOG2-1:0] muldiv_rd_p_addr_r;
    logic [ROB_DEPTH_LOG2:0]   muldiv_rob_addr_r;
    logic [BR_MASK_LEN-1:0] mul_br_mask, div_br_mask, bypass_br_mask;

    always_ff @(posedge clk) begin
        if (rst) begin
            muldiv_rvfi_stuff_r <= '0;
            muldiv_rd_p_addr_r  <= '0;
            muldiv_rob_addr_r   <= '0;
        end else begin
            if (mul_rvfi_stuff.commit & !(flush & mul_br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]])) begin
                muldiv_rvfi_stuff_r <= mul_rvfi_stuff;
                muldiv_rd_p_addr_r  <= mul_rd_p_addr;
                muldiv_rob_addr_r   <= mul_rob_addr;
            end else if (div_rvfi_stuff.commit & !(flush & div_br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]])) begin
                muldiv_rvfi_stuff_r <= div_rvfi_stuff;
                muldiv_rd_p_addr_r  <= div_rd_p_addr;
                muldiv_rob_addr_r   <= div_rob_addr;
            end else if (bypass_rvfi_stuff.commit & !(flush & bypass_br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]])) begin
                muldiv_rvfi_stuff_r <= bypass_rvfi_stuff;
                muldiv_rd_p_addr_r  <= bypass_rd_p_addr;
                muldiv_rob_addr_r   <= bypass_rob_addr;
            end else begin
                muldiv_rvfi_stuff_r.commit <= '0;
            end
        end
    end


    
    generate
        for (genvar i = 0; i < CDB_NUM - 1; i++) begin : cdb_prf_wire
            if (i < FU_ALU_NUM) begin
                assign prf_rd_addr[i] = alu_rd_p_addr[i];
                assign prf_rd_data[i] = (prf_rd_addr[i] != '0) ? alu_rvfi_stuff[i].rd_data : '0;
                assign prf_regf_we[i] = alu_rvfi_stuff[i].commit;

            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM) begin
                assign prf_rd_addr[i] = muldiv_rd_p_addr_r;
                assign prf_rd_data[i] = muldiv_rvfi_stuff_r.rd_data; 
                assign prf_regf_we[i] = muldiv_rvfi_stuff_r.commit;

            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1) begin
                // Load ports: mem index = i - FU_ALU_NUM - FU_MULDIV_NUM
                assign prf_rd_addr[i] = mem_rd_p_addr[i - FU_ALU_NUM - FU_MULDIV_NUM];
                assign prf_rd_data[i] = mem_rvfi_stuff[i - FU_ALU_NUM - FU_MULDIV_NUM].rd_data;
                assign prf_regf_we[i] = mem_rvfi_stuff[i - FU_ALU_NUM - FU_MULDIV_NUM].commit ? mem_rvfi_stuff[i - FU_ALU_NUM - FU_MULDIV_NUM].regf_we : '0;
            end else begin
                // BR (single port at index FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1)
                assign prf_rd_addr[i] = br_rd_p_addr;
                assign prf_rd_data[i] = (prf_rd_addr[i] != '0) ? fu_br_out : '0;
                assign prf_regf_we[i] = br_rvfi_stuff.commit;
            end
        end
        // Port CDB_NUM-1 is the store CDB — no PRF write port needed
    endgenerate


    // RS1 ports
    generate
        for (genvar i = 0; i < TOTAL_RS1_NUM; i++) begin : fu_prf_rs1
            if (i < FU_ALU_NUM) begin
                assign prf_rs1_addr[i] = rs_alu_rs1_p_addr[i];
                assign rs_alu_rs1_data[i] = prf_rs1_data[i];
            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM) begin
                assign prf_rs1_addr[i] = rs_muldiv_rs1_p_addr[i - FU_ALU_NUM];
                assign rs_muldiv_rs1_data[i - FU_ALU_NUM] = prf_rs1_data[i];
            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM + BACKEND_WIDTH) begin
                assign prf_rs1_addr[i]    = dp_prf_rs1_vr_addr[i-FU_ALU_NUM-FU_MULDIV_NUM];
                assign prf_dp_rs1_data[i - FU_ALU_NUM-FU_MULDIV_NUM] = prf_rs1_data[i];
            end else begin
                assign prf_rs1_addr[i] = rs_br_rs1_p_addr[i - FU_ALU_NUM - FU_MULDIV_NUM - BACKEND_WIDTH];
                assign rs_br_rs1_data[i - FU_ALU_NUM - FU_MULDIV_NUM - BACKEND_WIDTH] = prf_rs1_data[i];
            end
        end
    endgenerate

    // RS2 ports
    generate
        for (genvar i = 0; i < TOTAL_RS2_NUM; i++) begin : fu_prf_rs2
            if (i < FU_ALU_NUM) begin
                assign prf_rs2_addr[i] = rs_alu_rs2_p_addr[i];
                assign rs_alu_rs2_data[i] = prf_rs2_data[i];
            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM) begin
                assign prf_rs2_addr[i] = rs_muldiv_rs2_p_addr[i - FU_ALU_NUM];
                assign rs_muldiv_rs2_data[i - FU_ALU_NUM] = prf_rs2_data[i];
            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM + BACKEND_WIDTH) begin
                assign prf_rs2_addr[i]    = dp_prf_rs2_vr_addr[i-FU_ALU_NUM-FU_MULDIV_NUM];
                assign prf_dp_rs2_data[i-FU_ALU_NUM-FU_MULDIV_NUM] = prf_rs2_data[i];
            end else begin
                assign prf_rs2_addr[i] = rs_br_rs2_p_addr[i - FU_ALU_NUM - FU_MULDIV_NUM - BACKEND_WIDTH];
                assign rs_br_rs2_data[i - FU_ALU_NUM - FU_MULDIV_NUM - BACKEND_WIDTH] = prf_rs2_data[i];
            end
        end
    endgenerate

    generate
        for (genvar i = 0; i < CDB_NUM; i++) begin : cdb_assemble
            if (i < FU_ALU_NUM) begin
                always_comb begin
                    cdb_rob_stage_reg_n[i].rd_p_addr  = alu_rd_p_addr[i];
                    cdb_rob_stage_reg_n[i].rob_addr   = alu_rob_addr[i];
                    cdb_rob_stage_reg_n[i].rvfi_stuff = alu_rvfi_stuff[i];
                    cdb_rob_stage_reg_n[i].rvfi_stuff.dmem_rmask = '0;
                    cdb_rob_stage_reg_n[i].rvfi_stuff.dmem_wmask = '0;
                end

            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM) begin
                always_comb begin

                    cdb_rob_stage_reg_n[i].rd_p_addr  = muldiv_rd_p_addr_r;
                    cdb_rob_stage_reg_n[i].rob_addr   = muldiv_rob_addr_r;
                    cdb_rob_stage_reg_n[i].rvfi_stuff = muldiv_rvfi_stuff_r;
                    cdb_rob_stage_reg_n[i].rvfi_stuff.dmem_rmask = '0;
                    cdb_rob_stage_reg_n[i].rvfi_stuff.dmem_wmask = '0;
                end


            end else if (i < FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1) begin
                // Load ports: mem index = i - FU_ALU_NUM - FU_MULDIV_NUM
                always_comb begin
                    cdb_rob_stage_reg_n[i].rd_p_addr  = mem_rd_p_addr[i - FU_ALU_NUM - FU_MULDIV_NUM];
                    cdb_rob_stage_reg_n[i].rob_addr   = mem_rob_addr[i - FU_ALU_NUM - FU_MULDIV_NUM];
                    cdb_rob_stage_reg_n[i].rvfi_stuff = mem_rvfi_stuff[i - FU_ALU_NUM - FU_MULDIV_NUM];
                    // cdb_rob_stage_reg_n[i].rvfi_stuff.commit = cdb_rob_stage_reg_n[i].rvfi_stuff.commit;
                end

            end else if (i == FU_ALU_NUM + FU_MULDIV_NUM + FU_MEM_NUM - 1) begin
                // BR (single port)
                always_comb begin
                    cdb_rob_stage_reg_n[i].rd_p_addr  = br_rd_p_addr;
                    cdb_rob_stage_reg_n[i].rob_addr   = br_rob_addr;
                    cdb_rob_stage_reg_n[i].rvfi_stuff = br_rvfi_stuff;
                    cdb_rob_stage_reg_n[i].rvfi_stuff.rd_data    = fu_br_out;
                    cdb_rob_stage_reg_n[i].rvfi_stuff.pc_next    = flush_target;
                    cdb_rob_stage_reg_n[i].rvfi_stuff.dmem_rmask = '0;
                    cdb_rob_stage_reg_n[i].rvfi_stuff.dmem_wmask = '0;
                end
            end else begin
                // Store port (CDB_NUM-1): mem index = FU_MEM_NUM-1
                always_comb begin
                    cdb_rob_stage_reg_n[i].rd_p_addr  = mem_rd_p_addr[FU_MEM_NUM - 1];
                    cdb_rob_stage_reg_n[i].rob_addr   = mem_rob_addr[FU_MEM_NUM - 1];
                    cdb_rob_stage_reg_n[i].rvfi_stuff = mem_rvfi_stuff[FU_MEM_NUM - 1];
                    // cdb_rob_stage_reg_n[i].rvfi_stuff.commit = cdb_rob_stage_reg_n[i].rvfi_stuff.commit;
                end
            end
        end
    endgenerate

    //ROB - RRF Signals
    logic [4:0] rrf_rd_addr [COMMIT_WIDTH];
    logic [PRF_DEPTH_LOG2-1:0] rrf_rd_data [COMMIT_WIDTH];
    logic rrf_regf_we [COMMIT_WIDTH];

    // ROB - Branch Mask Unit Signals
    logic mask_commit[COMMIT_WIDTH];
    logic [BR_MASK_LEN-1:0] mask_clear;

    //ROB - LSQ Signals
    logic [ROB_DEPTH_LOG2:0]       rob_tail;
    logic [ROB_DEPTH_LOG2:0]       rob_tail_next;

    //Freelist - RRF signals
    logic   [PRF_DEPTH_LOG2-1:0]  rrf_fl_data[COMMIT_WIDTH]; 

    // Snoop bus (CDB_NUM-1): for RS/PRF snooping, excludes mem CDB port
    logic                        cdb_valid_snoop    [CDB_NUM-1];
    logic [PRF_DEPTH_LOG2-1:0]   cdb_rd_p_addr_snoop[CDB_NUM-1];
    logic [31:0]                 cdb_rd_data_snoop  [CDB_NUM-1];

    // ROB bus (CDB_NUM): full width including mem port
    logic                        cdb_valid_bus      [CDB_NUM];
    logic [ROB_DEPTH_LOG2:0]     cdb_rob_addr_bus   [CDB_NUM];
    logic [PRF_DEPTH_LOG2-1:0]   cdb_rd_p_addr_bus  [CDB_NUM];

    generate
        for (genvar i = 0; i < CDB_NUM-1; i++) begin : cdb_snoop_gen
            assign cdb_valid_snoop[i]       = cdb_rob_stage_reg_n[i].rvfi_stuff.commit;
            assign cdb_rd_p_addr_snoop[i]   = cdb_rob_stage_reg_n[i].rd_p_addr;
            assign cdb_rd_data_snoop[i]     = prf_rd_data[i];
        end
        for (genvar i = 0; i < CDB_NUM; i++) begin : cdb_rob_gen
            assign cdb_valid_bus[i]    = cdb_rob_stage_reg_n[i].rvfi_stuff.commit;
            assign cdb_rob_addr_bus[i] = cdb_rob_stage_reg_n[i].rob_addr;

            if (i < CDB_NUM-1) begin : rd_p_normal
                assign cdb_rd_p_addr_bus[i] = cdb_rob_stage_reg_n[i].rd_p_addr;
            end else begin : rd_p_zero
                assign cdb_rd_p_addr_bus[i] = '0;
            end
        end
    endgenerate

    //Backpressure Signals
    logic if1_if2_bp;               //Propagation of br_mask and iq
    logic br_mask_bp;               //Branch mask can't accept new requests
    logic iq_bp;                    //Instruction queue is full
    logic id_rn_bp;                 //Rename can't accept decoded signals
    logic rn_dp_bp;                 //Dispatch can't accept rename
    logic rob_bp;                   //ROB is full : propagates to dispatch
    logic dp_rs_alu_bp;             //Reservation station(s) are full
    logic dp_rs_muldiv_bp;
    logic dp_rs_br_bp;
    logic dp_rs_lq_bp;
    logic dp_rs_sq_bp;
    logic dp_rs_stall;              //Some reservation stations are not ready

    always_ff @ (posedge clk) begin
        for (integer unsigned s = 0; s < FRONTEND_WIDTH; s++) begin
            if (rst | flush | (if2_jump & !if1_if2_bp)) begin
                if1_if2_stage_reg[s] <= '0;
                  
            end else if (!if1_if2_bp) begin
                if1_if2_stage_reg[s] <= if1_if2_stage_reg_n[s];
            end 
        end

        if (rst | flush | (if2_jump & !if1_if2_bp)) begin
            if1_if2_pack_reg <= '0;
        end else if (!if1_if2_bp) begin
            if1_if2_pack_reg <= if1_if2_pack_reg_n;
        end 

        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            //Between fetch and decode we have fifo
            //Decode and Rename Stage Reg
            if (rst | flush) begin
                id_rn_stage_reg[s] <= '0;
            end else if (!id_rn_bp) begin
                id_rn_stage_reg[s] <= id_rn_stage_reg_n[s];
            end else begin
                id_rn_stage_reg[s].br_mask <= id_rn_stage_reg[s].br_mask & mask_clear;
            end
            //Rename and Dispatch Stage Reg
            if (rst | flush) begin
                rn_dp_stage_reg[s] <= '0;
            end else if (!rn_dp_bp) begin
                rn_dp_stage_reg[s] <= rn_dp_stage_reg_n[s];
            end else begin
                rn_dp_stage_reg[s].br_mask <= rn_dp_stage_reg[s].br_mask & mask_clear;
            end
            //Reservation Stations dont need stage register since they have storage units
            //Maybe consider having another stage register between alu and cdb bus
        end
    end


    cache_adapter_nb #(
        .UFP_DATA_WIDTH(256),
        .DRAM_DATA_WIDTH(64)
    ) cache_adapter_nb_inst (
        .clk(clk),
        .rst(rst),

        //Arbiter Signals
        .ufp_addr(adapter_addr),
        .ufp_read(adapter_read),
        .ufp_write(adapter_write),
        .ufp_wdata(adapter_wdata),
        .ufp_acc(adapter_acc),
        .ufp_resp(adapter_resp),
        .ufp_raddr(adapter_raddr),
        .ufp_rdata(adapter_rdata),

        //DRAM Signals
        .dram_addr(dram_addr),
        .dram_read(dram_read),
        .dram_write(dram_write),
        .dram_wdata(dram_wdata),
        .dram_ready(dram_ready),
        .dram_raddr(dram_raddr),
        .dram_rdata(dram_rdata),
        .dram_rvalid(dram_rvalid)
    );

    cache_arbiter arbiter_inst (
        .clk        (clk),
        .rst        (rst),

        .dfp_addr   (adapter_addr),
        .dfp_read   (adapter_read),
        .dfp_write  (adapter_write),
        .dfp_wdata  (adapter_wdata),
        .dfp_acc    (adapter_acc),
        .dfp_resp   (adapter_resp),
        .dfp_raddr  (adapter_raddr),
        .dfp_rdata  (adapter_rdata),

        .icache_addr(icache_addr),
        .icache_read(icache_read),
        .icache_acc (icache_acc),
        .icache_prio(icache_prio),

        .dcache_addr(dcache_addr),
        .dcache_read(dcache_read),
        .dcache_write(dcache_write),
        .dcache_wdata(dcache_wdata),
        .dcache_acc (dcache_acc),

        .ufp_resp   (cachebus_resp),
        .ufp_rdata  (cachebus_rdata),
        .ufp_raddr  (cachebus_raddr)
    );

    cache_ro_dm_prf_nb #(
        .LINE_SIZE      (CACHE_LINE_SIZE),
        .UFP_LINE_SIZE  (FETCH_WIDTH),
        .SET_NUM_LOG2   (ICACHE_SET_NUM_LOG2)
    ) icache_inst (
        .clk        (clk),
        .rst        (rst),

        // CPU side (UFP)
        .ufp_addr   (imem_addr),
        .ufp_read   (imem_read),
        .ufp_rdata  (imem_rdata),
        .ufp_resp   (imem_resp),
        .ufp_busy   (imem_busy),
        .ufp_interrupt(imem_interrupt),

        // Memory side (DFP)
        .dfp_addr   (icache_addr),
        .dfp_read   (icache_read),
        .dfp_acc    (icache_acc),
        .dfp_prio   (icache_prio),
        .dfp_rdata  (cachebus_rdata),
        .dfp_resp   (cachebus_resp),
        .dfp_raddr  (cachebus_raddr),

        .dfp_dcache_match(dram_dcache_match)
    );

    //Always Prioritize Flush over IF2 Jump Prediction
    logic fetch_branch;
    logic [31:0] fetch_branch_dst;
    logic [63:0] fetch_branch_ord;

    always_comb begin
        fetch_branch = (if2_jump & !if1_if2_bp) | flush;
        fetch_branch_dst = flush ? flush_target : if2_if1_dst;
        fetch_branch_ord = flush ? flush_ord : if2_if1_ord;
        fetch_branch_ord = fetch_branch_ord + 1'b1;
    end


    fetch fetch_inst (
        .clk                (clk),
        .rst                (rst),

        .imem_addr          (imem_addr),
        .imem_read          (imem_read),

        .imem_rdata         (imem_rdata),
        .imem_resp          (imem_resp),
        .imem_busy          (imem_busy),
        .imem_interrupt     (imem_interrupt),

        .branch             (fetch_branch),
        .br_dst             (fetch_branch_dst),
        .br_ord             (fetch_branch_ord),

        .pred_pc            (if1_pred_pc),
        .pred_req           (pred_req), 

        .stall              (if1_if2_bp),

        .if1_if2_stage_reg_n  (if1_if2_stage_reg_n),
        .if1_if2_pack_reg_n   (if1_if2_pack_reg_n)
    );

    fetch2 fetch2_inst (
        .clk(clk),
        .rst(rst),
        .pht_counter(pht_counter),
        .pht_index(pht_index),
        .ras_empty(ras_empty),
        .ras_dst(ras_dst),
        .ras_pop(ras_pop),
        .ras_push(ras_push),
        .ras_pcp4(ras_pcp4),
        .earliest_jump(if2_earliest_jump),
        .fetch_dst(if2_if1_dst),
        .fetch_ord(if2_if1_ord),
        .if2_jump(if2_jump),
        .br_mask(br_mask),
        .br_mask_req(br_mask_req),
        .mask_addr(br_mask_addr),
        .br_mask_bp(br_mask_bp),
        .iq_bp(iq_bp),
        .if1_if2_bp(if1_if2_bp),
        .iq_queue(iq_queue),
        .flush(flush),
        .if1_if2_stage_reg(if1_if2_stage_reg),
        .if1_if2_pack_reg(if1_if2_pack_reg),
        .if2_id_stage_reg_n(if2_id_stage_reg_n)
    );

    logic iq_empty;

    inst_queue iq_inst (
        .clk       (clk),
        .rst       (rst | flush),
        .data_in   (if2_id_stage_reg_n),
        .valid_in  (iq_queue),
        .deque     (!id_rn_bp),
        .data_out  (if2_id_stage_reg),
        .mask_clear(mask_clear),
        .br_mask_bp(br_mask_bp),
        .full      (iq_bp),
        .empty     (iq_empty)
    );

    decode decode_inst [BACKEND_WIDTH] (
        .if2_id_stage_reg (if2_id_stage_reg),
        .mask_clear(mask_clear),
        .id_rn_stage_reg_n (id_rn_stage_reg_n)
    );
    
    rename rename_inst (
        .rst                (rst),
        .rn_fl_req          (rn_fl_req),    
        .fl_rn_rd_p_addr    (fl_rn_rd_p_addr),    
        .fl_rn_empty        (fl_rn_empty),    
        .rn_rat_rs1_addr    (rn_rat_rs1_addr),    
        .rn_rat_rs2_addr    (rn_rat_rs2_addr),    
        .rn_rat_rd_addr     (rn_rat_rd_addr),    
        .rn_rat_rd_rat_we   (rn_rat_rd_rat_we),
        .rat_rn_rs1_p_addr  (rat_rn_rs1_p_addr),    
        .rat_rn_rs2_p_addr  (rat_rn_rs2_p_addr),    
        .rn_dp_bp           (rn_dp_bp),
        .id_rn_bp           (id_rn_bp),
        .mask_clear         (mask_clear),
        .checkpoint         (checkpoint),
        .checkpoint_addr    (checkpoint_addr),
        .id_rn_stage_reg    (id_rn_stage_reg),
        .rn_dp_stage_reg_n  (rn_dp_stage_reg_n)
        
    );
    logic lsq_checkpoint                              [BACKEND_WIDTH];
    logic [$clog2(BR_MASK_LEN):0] lsq_checkpoint_addr [BACKEND_WIDTH];

    dispatch dispatch_inst (
        .rst (rst),
        .dp_rob_insert       (dp_rob_insert),
        .rob_dp_addr         (rob_dp_addr),
        .dp_prf_rs1_vr_addr  (dp_prf_rs1_vr_addr),
        .dp_prf_rs2_vr_addr  (dp_prf_rs2_vr_addr),
        .prf_dp_rs1_data     (prf_dp_rs1_data),
        .prf_dp_rs2_data     (prf_dp_rs2_data),
        .prf_dp_rs1_vr       (prf_dp_rs1_vr),
        .prf_dp_rs2_vr       (prf_dp_rs2_vr),
        .cdb_valid           (cdb_valid_snoop),
        .cdb_rd_p_addr       (cdb_rd_p_addr_snoop),
        .cdb_rd_data         (prf_rd_data),
        .rs_alu_sel          (rs_alu_sel),
        .rs_br_sel           (rs_br_sel),
        .rs_muldiv_sel       (rs_muldiv_sel),
        .rs_lq_sel           (rs_lq_sel),
        .rs_sq_sel           (rs_sq_sel),
        .rob_bp              (rob_bp),
        .dp_rs_alu_bp        (dp_rs_alu_bp),
        .dp_rs_br_bp         (dp_rs_br_bp),
        .dp_rs_muldiv_bp     (dp_rs_muldiv_bp),
        .dp_rs_lq_bp         (dp_rs_lq_bp),
        .dp_rs_sq_bp         (dp_rs_sq_bp),
        .rn_dp_bp            (rn_dp_bp),
        .dp_rs_stall         (dp_rs_stall),
        .checkpoint          (lsq_checkpoint),
        .checkpoint_addr     (lsq_checkpoint_addr),
        .mask_clear          (mask_clear),
        .rn_dp_stage_reg     (rn_dp_stage_reg),
        .dp_rob_stage_reg_n  (dp_rob_stage_reg_n),
        .dp_res_stage_reg_n  (dp_res_bus)
    );

    rat_2 rat_inst (
        .clk        (clk),
        .rst        (rst),
        .regf_we    (rn_rat_rd_rat_we),
        .rd_data    (fl_rn_rd_p_addr),      //Renamed physical addresses come from free list
        .rs1_addr   (rn_rat_rs1_addr),
        .rs2_addr   (rn_rat_rs2_addr),
        .rd_addr    (rn_rat_rd_addr),
        .rs1_data   (rat_rn_rs1_p_addr),
        .rs2_data   (rat_rn_rs2_p_addr),
        .id_rn_bp   (id_rn_bp),
        .flush      (flush),
        .flush_addr (flush_addr),
        .checkpoint (checkpoint),
        .checkpoint_addr(checkpoint_addr)
    );

    //Reservation stations

    rs_alu_2 rs_alu_inst (
        .clk                (clk),
        .rst                (rst),
        .rs_sel             (rs_alu_sel),
        .cdb_valid          (cdb_valid_snoop),
        .cdb_rd_p_addr      (cdb_rd_p_addr_snoop),    //CDB snoop
        .cdb_rd_data        (cdb_rd_data_snoop),
        .rs1_p_addr         (rs_alu_rs1_p_addr),
        .rs2_p_addr         (rs_alu_rs2_p_addr),
        .prf_rs1_data       (rs_alu_rs1_data),
        .prf_rs2_data       (rs_alu_rs2_data),
        .dp_rs_bp           (dp_rs_alu_bp),
        .dp_rs_stall        (dp_rs_stall),
        .flush              (flush),
        .flush_addr         (flush_addr),
        .mask_clear         (mask_clear),
        .alu_fwd_valid      (alu_fwd_valid),
        .alu_fwd_p_addr     (alu_fwd_p_addr),
        .dp_res_stage_reg   (dp_res_bus),
        .rs_fu_stage_reg_n  (alu_rs_fu_stage_reg_n)
    );

    fu_alu_s2 fu_alu_inst [FU_ALU_NUM] (
        .clk                (clk),
        .rst                (rst),
        .alu_rs_fu_stage_reg(alu_rs_fu_stage_reg_n),
        .cdb_rvfi_stuff     (alu_rvfi_stuff),
        .cdb_rd_p_addr      (alu_rd_p_addr),
        .cdb_rob_addr       (alu_rob_addr)

    );

    logic div_busy;
    logic bypass_busy;
    logic a_bypass_valid [FU_MULDIV_NUM];
    logic b_bypass_valid [FU_MULDIV_NUM];

    //MULDIV Section
    rs_muldiv rs_muldiv_inst (
        .clk                (clk),
        .rst                (rst),
        .rs_sel             (rs_muldiv_sel),
        .cdb_valid          (cdb_valid_snoop),
        .cdb_rd_p_addr      (cdb_rd_p_addr_snoop),    //CDB snoop
        .rs1_p_addr         (rs_muldiv_rs1_p_addr),
        .rs2_p_addr         (rs_muldiv_rs2_p_addr),
        .prf_rs1_data       (rs_muldiv_rs1_data),
        .prf_rs2_data       (rs_muldiv_rs2_data),
        .dp_rs_bp           (dp_rs_muldiv_bp),
        .dp_rs_stall        (dp_rs_stall),
        .flush              (flush),
        .flush_addr         (flush_addr),
        .mask_clear         (mask_clear),
        .dp_res_stage_reg   (dp_res_bus),
        .rs_fu_stage_reg_n  (muldiv_rs_fu_stage_reg_n),
        .div_busy           (div_busy),
        .bypass_busy        (bypass_busy),
        .bypass             (bypass),
        .a_bypass_valid     (a_bypass_valid),
        .b_bypass_valid     (b_bypass_valid)
    );

    fu_mul fu_mul_inst (
        .clk                    (clk),
        .rst                    (rst),
        .muldiv_rs_fu_stage_reg (muldiv_rs_fu_stage_reg_n[0]),
        .flush                  (flush),
        .flush_addr             (flush_addr),
        .mask_clear             (mask_clear),
        .cdb_rvfi_stuff         (mul_rvfi_stuff),
        .cdb_rd_p_addr          (mul_rd_p_addr),
        .cdb_rob_addr           (mul_rob_addr),
        .bypass                 (bypass[0]),
        .mul_br_mask            (mul_br_mask)
    );

    fu_div fu_div_inst (
        .clk                    (clk),
        .rst                    (rst),
        .muldiv_rs_fu_stage_reg (muldiv_rs_fu_stage_reg_n[0]),
        .flush                  (flush),
        .flush_addr             (flush_addr),
        .mask_clear             (mask_clear),
        .cdb_rvfi_stuff         (div_rvfi_stuff),
        .cdb_rd_p_addr          (div_rd_p_addr),
        .cdb_rob_addr           (div_rob_addr),
        .mul_commit             (mul_rvfi_stuff.commit),
        .busy                   (div_busy),
        .bypass                 (bypass[0]),
        .div_br_mask            (div_br_mask)
    );

    muldiv_bypass muldiv_bypass_inst(
        .clk                    (clk),
        .rst                    (rst),
        .muldiv_rs_fu_stage_reg (muldiv_rs_fu_stage_reg_n[0]),
        .bypass                 (bypass[0]), 
        .a_bypass_valid         (a_bypass_valid[0]),
        .b_bypass_valid         (b_bypass_valid[0]),
        .flush                  (flush),
        .flush_addr             (flush_addr),
        .mask_clear             (mask_clear),
        .cdb_rvfi_stuff         (bypass_rvfi_stuff),
        .cdb_rd_p_addr          (bypass_rd_p_addr),
        .cdb_rob_addr           (bypass_rob_addr),
        .mul_div_commit         (mul_rvfi_stuff.commit | div_rvfi_stuff.commit),
        .bypass_busy            (bypass_busy),
        .bypass_br_mask         (bypass_br_mask)
            
    );

    rs_br_2 rs_br_inst (
        .clk                (clk),
        .rst                (rst),
        .rs_sel             (rs_br_sel),
        .cdb_valid          (cdb_valid_snoop),
        .cdb_rd_p_addr      (cdb_rd_p_addr_snoop),
        .cdb_rd_data        (cdb_rd_data_snoop),
        .rs1_p_addr         (rs_br_rs1_p_addr),
        .rs2_p_addr         (rs_br_rs2_p_addr),
        .prf_rs1_data       (rs_br_rs1_data),
        .prf_rs2_data       (rs_br_rs2_data),
        .dp_rs_bp           (dp_rs_br_bp),
        .dp_rs_stall        (dp_rs_stall),
        .flush              (flush),
        .flush_addr         (flush_addr),
        .mask_clear         (mask_clear),
        .alu_fwd_valid      (alu_fwd_valid),
        .alu_fwd_p_addr     (alu_fwd_p_addr),
        .dp_res_stage_reg   (dp_res_bus),
        .rs_fu_stage_reg_n  (br_rs_fu_stage_reg_n)
    );

    fu_br_s2 fu_br_inst (
        .clk                (clk),
        .rst                (rst),
        .br_rs_fu_stage_reg (br_rs_fu_stage_reg_n[0]),
        .br_res             (br_res),
        .flush              (flush),
        .flush_addr         (flush_addr),
        .flush_mask         (flush_mask),
        .fu_out             (fu_br_out),
        .br_target          (flush_target),
        .ord_target         (flush_ord),
        .cdb_is_br          (cdb_br_is_br),
        .cdb_is_jalr        (cdb_br_is_jalr),

        .cdb_rvfi_stuff     (br_rvfi_stuff),
        .cdb_rd_p_addr      (br_rd_p_addr),
        .cdb_rob_addr       (br_rob_addr),

        .cdb_pht_counter    (br_pht_counter),
        .cdb_pht_index      (br_pht_index)
    );

    //RS LSQ
    rs_lsq rs_lsq_inst (
        .clk                (clk),
        .rst                (rst),
        .lq_sel             (rs_lq_sel),
        .sq_sel             (rs_sq_sel),
        .cdb_valid          (cdb_valid_snoop),
        .cdb_rd_p_addr_i    (cdb_rd_p_addr_snoop),
        .cdb_rd_data_i      (prf_rd_data), 
        .dp_lq_bp           (dp_rs_lq_bp), 
        .dp_sq_bp           (dp_rs_sq_bp), 
        .dp_rs_stall        (dp_rs_stall),
        .dcache_addr        (lsq_addr),
        .dcache_read        (lsq_read),
        .dcache_wmask       (lsq_wmask),
        .dcache_pload       (lsq_pload),
        .dcache_rdata       (lsq_rdata),
        .dcache_wdata       (lsq_wdata),
        .dcache_resp        (dmem_resp),
        .dcache_acc         (dmem_acc),
        .dcache_raddr       (dmem_raddr),
        .flush              (flush),
        .flush_addr         (flush_addr),
        .mask_clear         (mask_clear),
        .rob_tail           (rob_tail),
        .rob_tail_next      (rob_tail_next),
        .dp_res_stage_reg   (dp_res_bus),
        .cdb_rvfi_stuff     (mem_rvfi_stuff),
        .cdb_rd_p_addr_o    (mem_rd_p_addr),
        .cdb_rob_addr       (mem_rob_addr),
        .checkpoint         (lsq_checkpoint),
        .checkpoint_addr    (lsq_checkpoint_addr)
    );

    cache_nb_npp_4a dcache_inst (
        .clk            (clk),
        .rst            (rst),
        .ufp_addr       (lsq_addr),
        .ufp_read       (lsq_read),
        .ufp_wmask      (lsq_wmask),
        .ufp_rdata      (lsq_rdata),
        .ufp_wdata      (lsq_wdata),
        .ufp_pload      (lsq_pload),
        .ufp_resp       (dmem_resp),
        .ufp_acc        (dmem_acc),
        .ufp_raddr      (dmem_raddr),
        .dfp_addr       (dcache_addr),
        .dfp_read       (dcache_read),
        .dfp_write      (dcache_write),
        .dfp_rdata      (cachebus_rdata),
        .dfp_wdata      (dcache_wdata),
        .dfp_resp       (cachebus_resp),
        .dcache_raddr   (cachebus_raddr),
        .dfp_acc        (dcache_acc),
        .dfp_dcache_match (dram_dcache_match)
    );

    //RRF sends out to free list    : technically data is still valid (not overwritten)
    //Free list sends out to rename : the destination needs to wait for the new data, so invalidate
    logic prf_rd_invalidate[BACKEND_WIDTH];
    generate
        for (genvar i = 0; i < BACKEND_WIDTH; i++) begin : inv_wire
            assign prf_rd_invalidate[i] = ~rn_fl_req[i];
        end
    endgenerate

    prf prf_inst (
        .clk (clk),
        .rst (rst),
        .regf_we     (prf_regf_we),
        .rd_data     (prf_rd_data),
        .rs1_addr    (prf_rs1_addr),
        .rs2_addr    (prf_rs2_addr),
        .rd_addr     (prf_rd_addr),
        .rs1_data    (prf_rs1_data),
        .rs2_data    (prf_rs2_data),
        .rd_vw_addr  (fl_rn_rd_p_addr),
        .rd_w_v      (prf_rd_invalidate),
        .rs1_vr_addr (dp_prf_rs1_vr_addr),
        .rs2_vr_addr (dp_prf_rs2_vr_addr),
        .rs1_v       (prf_dp_rs1_vr),
        .rs2_v       (prf_dp_rs2_vr),
        .id_rn_bp    (id_rn_bp),
        .flush       (flush)
    );

    rob rob_inst (
        .clk                (clk),
        .rst                (rst),
        .dp_rob_insert      (dp_rob_insert),
        .dp_rs_stall        (dp_rs_stall),
        .rob_dp_addr        (rob_dp_addr),
        .rob_bp             (rob_bp),
        .cdb_valid          (cdb_valid_bus),
        .cdb_rd_p_addr      (cdb_rd_p_addr_bus),
        .cdb_rob_addr       (cdb_rob_addr_bus),
        .cdb_rob_stage_reg  (cdb_rob_stage_reg_n),
        .flush              (flush),
        .flush_addr         (flush_addr),
        .cdb_br_is_br       (cdb_br_is_br),
        .cdb_br_is_jalr     (cdb_br_is_jalr),
        .dp_rob_stage_reg   (dp_rob_stage_reg_n),  
        .rrf_rd_addr        (rrf_rd_addr),
        .rrf_rd_data        (rrf_rd_data),
        .rrf_regf_we        (rrf_regf_we),
        .mask_commit        (mask_commit),
        .mask_clear         (mask_clear),
        .rob_tail           (rob_tail),
        .rob_tail_next      (rob_tail_next)
    );
    
    rrf rrf_inst (
        .clk      (clk),
        .rst      (rst),
        .regf_we  (rrf_regf_we),
        .rd_data  (rrf_rd_data),
        .rs1_addr (rrf_rd_addr),
        .rd_addr  (rrf_rd_addr),
        .rs1_data (rrf_fl_data)
    );

    logic fl_queue [COMMIT_WIDTH];
    always_comb begin
        for (integer unsigned i = 0; i < COMMIT_WIDTH; i++) begin
            fl_queue[i] = rrf_regf_we[i] & (rrf_rd_addr[i] != '0);
        end
    end
    
    freelist freelist_inst (
        .clk                (clk),
        .rst                (rst),
        .data_in            (rrf_fl_data),
        .queue              (fl_queue),
        .deque              (rn_fl_req),
        .data_out           (fl_rn_rd_p_addr),
        .empty              (fl_rn_empty),
        .rn_dp_bp           (rn_dp_bp),
        .flush              (flush),
        .flush_addr         (flush_addr),
        .checkpoint         (checkpoint),
        .checkpoint_addr    (checkpoint_addr)
    );

    //EBR Prediction Modules
    br_mask br_mask_inst (
        .clk(clk),
        .rst(rst),
        .mask_req(br_mask_req),
        .mask_flush(flush),
        .mask_fl_addr(flush_addr),
        .mask_replace(flush_mask),
        .mask_commit(mask_commit),
        .full(br_mask_bp),
        .if1_if2_bp(if1_if2_bp),
        .mask_addr(br_mask_addr),
        .mask(br_mask)
    );

    ras ras_inst (
        .clk(clk),
        .rst(rst),
        .ras_dst(ras_dst),
        .empty(ras_empty),
        .ras_pop(ras_pop),
        .ras_push(ras_push),
        .ras_push_data(ras_pcp4),
        .earliest_jump(if2_earliest_jump),
        .if1_if2_bp(if1_if2_bp),
        .checkpoint(br_mask_req),
        .checkpoint_addr(br_mask_addr),
        .flush(flush),
        .flush_addr(flush_addr)
    );

    gshare gshare_inst (
        .clk                (clk),
        .rst                (rst),
        .if1_pc             (if1_pred_pc),
        .pred_req           (pred_req),
        .if1_stall          (if1_if2_bp),
        .pht_counter        (pht_counter),
        .pht_index          (pht_index),
        .checkpoint         (br_mask_req),
        .checkpoint_addr    (br_mask_addr),

        .flush              (flush),
        .broadcast_is_valid (br_rvfi_stuff.commit),
        .broadcast_is_br    (cdb_br_is_br),
        .flush_result       (br_res),
        .flush_pht_index    (br_pht_index),
        .flush_pht_counter  (br_pht_counter),
        .flush_addr         (flush_addr)
    );
    
endmodule : cpu
