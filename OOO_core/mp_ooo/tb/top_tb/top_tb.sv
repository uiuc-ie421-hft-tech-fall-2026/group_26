import params::*;

// DRAM interface
dram_if dram(.clk(clk), .rst(rst));

//RVFI Monitor
mon_itf #(.CHANNELS(`RVFI_CHANNELS)) mon_itf(.clk(clk), .rst(rst));
monitor  #(
    .CHANNELS       (`RVFI_CHANNELS),
    .SPIKE_DPI      (1),
    .RISCV_FORMAL   (1),
    .UNKNOWN_SIGNALS(1),
    .COMMIT_LOG     (1),
    .ROI            (1)
) monitor(.mon_itf(mon_itf)); // Set SPIKE_DPI to 0 if using random_tb.

// DUT
cpu dut(
    .clk            (clk),
    .rst            (rst),
    .dram_addr      (dram.addr),
    .dram_read      (dram.read),
    .dram_write     (dram.write),
    .dram_wdata     (dram.wdata),
    .dram_ready     (dram.ready),
    .dram_raddr     (dram.raddr),
    .dram_rdata     (dram.rdata),
    .dram_rvalid    (dram.rvalid)
);

// Memory model
memory_model memory_model(
    .clk(clk),
    .dram_clk(dram_clk),
    .rst(rst),
    .dram_if(dram.dram)
);

logic [PRF_DEPTH_LOG2-1:0] rrf_mapping[32];
logic [31:0] rrf_data[32];

always_comb begin
    rrf_mapping[0] = '0;
    rrf_data[0] = '0;
    for (integer unsigned i = 1; i < 32; i++) begin
        rrf_mapping[i] = dut.rrf_inst.data[i];
        rrf_data[i] = dut.prf_inst.data[rrf_mapping[i]];
    end
end

//Used to detect errors in branch mask unit
logic [$clog2(BR_MASK_LEN):0] br_mask_count;
always_comb begin
    br_mask_count = '0;
    for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
        br_mask_count = br_mask_count + dut.br_mask_inst.mask_array[i];
    end
end

//Count total cycles
int total_cycles_count;

//Count how many cycles we are backpressuring
//To identify bottlenecks
int if1_if2_bp_count;
int br_mask_bp_count;
int iq_bp_count;
int iq_empty_count;
int id_rn_bp_count;
int rn_dp_bp_count;
int fl_bp_count;
int rob_bp_count;
int dp_rs_alu_bp_count;
int dp_rs_muldiv_bp_count;
int dp_rs_br_bp_count;
int dp_rs_lq_bp_count;
int dp_rs_sq_bp_count;
int dp_rs_stall_count;

//Check fetch wait count and hit rate 
int imem_bp_count;

//Check mispredictions
int branch_flush_count;
int branch_predict_count;
int jalr_flush_count;
int jalr_predict_count;
real branch_mispredict_rate;
real jalr_mispredict_rate;
real overall_mispredict_rate;

always_comb begin
    if (branch_flush_count != 0) begin
        branch_mispredict_rate = (branch_flush_count * 100.0) / branch_predict_count;
    end else begin
        branch_mispredict_rate = 0.0;
    end

    if (jalr_flush_count != 0) begin
        jalr_mispredict_rate = (jalr_flush_count * 100.0) / jalr_predict_count;
    end else begin
        jalr_mispredict_rate = 0.0;
    end

    if ((branch_flush_count + jalr_flush_count) != 0) begin
        overall_mispredict_rate = ((branch_flush_count + jalr_flush_count)  * 100.0) / (branch_predict_count + jalr_predict_count);
    end else begin
        overall_mispredict_rate = 0.0;
    end
end

//Check Utilization Rate
int iq_util_max;
int ras_util_max;
int br_mask_util_max;
int rs_alu_util_max;
int rs_muldiv_util_max;
int rs_br_util_max;
int rs_lq_util_max;
int rs_sq_util_max;
int rob_util_max;
int prf_util_max;

//Check Cache Stats
int icache_resp_count, icache_miss_count, icache_alloc_count;
int dcache_resp_count, dcache_wb_count, dcache_alloc_count;
real icache_miss_rate;
real icache_alloc_rate;
real dcache_wb_rate;
real dcache_alloc_rate;

always_comb begin
    if (icache_resp_count != 0) begin
        icache_alloc_rate = (icache_alloc_count * 100.0) / icache_resp_count;
    end else begin
        icache_alloc_rate = 0.0;
    end

    if (icache_resp_count != 0) begin
        icache_miss_rate = (icache_miss_count * 100.0) / icache_resp_count;
    end else begin
        icache_miss_rate = 0.0;
    end

    if (dcache_resp_count != 0) begin
        dcache_wb_rate = (dcache_wb_count * 100.0) / dcache_resp_count;
    end else begin
        dcache_wb_rate = 0.0;
    end

    if (dcache_resp_count != 0) begin
        dcache_alloc_rate = (dcache_alloc_count * 100.0) / dcache_resp_count;
    end else begin
        dcache_alloc_rate = 0.0;
    end
end

//TODO: Add max alu fu utilization per cycle

always @(posedge clk) begin
    if (rst) begin
        total_cycles_count      <= '0;
        imem_bp_count           <= '0;
        if1_if2_bp_count        <= '0;
        br_mask_bp_count        <= '0;
        iq_bp_count             <= '0;
        iq_empty_count          <= '0;
        id_rn_bp_count          <= '0;
        rn_dp_bp_count          <= '0;
        fl_bp_count             <= '0;
        rob_bp_count            <= '0;
        dp_rs_alu_bp_count      <= '0;
        dp_rs_muldiv_bp_count   <= '0;
        dp_rs_br_bp_count       <= '0;
        dp_rs_lq_bp_count       <= '0;
        dp_rs_sq_bp_count       <= '0;
        dp_rs_stall_count       <= '0;
        branch_flush_count      <= '0;
        branch_predict_count    <= '0;
        jalr_flush_count        <= '0;
        jalr_predict_count      <= '0;
        iq_util_max             <= '0;
        ras_util_max            <= '0;
        br_mask_util_max        <= '0;        
        rs_alu_util_max         <= '0;    
        rs_muldiv_util_max      <= '0;        
        rs_br_util_max          <= '0;    
        rs_lq_util_max          <= '0;    
        rs_sq_util_max          <= '0;    
        rob_util_max            <= '0;
        prf_util_max            <= 32;  
        icache_resp_count       <= '0;
        icache_miss_count       <= '0;
        icache_alloc_count      <= '0;
        dcache_resp_count       <= '0;
        dcache_wb_count         <= '0;
        dcache_alloc_count      <= '0;
    end else begin
        total_cycles_count      <= total_cycles_count       + !rst;
        imem_bp_count           <= imem_bp_count            + (!rst & !dut.imem_resp & !dut.imem_read & !dut.imem_busy & !dut.if1_if2_bp);
        if1_if2_bp_count        <= if1_if2_bp_count         + dut.if1_if2_bp;
        br_mask_bp_count        <= br_mask_bp_count         + (dut.br_mask_bp & (dut.br_mask_req != '0));
        iq_bp_count             <= iq_bp_count              + (dut.iq_bp & (dut.iq_queue != '0));
        iq_empty_count          <= iq_empty_count           + (dut.iq_empty & (dut.id_rn_bp != '0));
        id_rn_bp_count          <= id_rn_bp_count           + dut.id_rn_bp;
        rn_dp_bp_count          <= rn_dp_bp_count           + dut.rn_dp_bp;
        fl_bp_count             <= fl_bp_count              + (dut.fl_rn_empty & (dut.freelist_inst.deque != '0));
        rob_bp_count            <= rob_bp_count             + (dut.rob_bp & (dut.dp_rob_insert != '0));
        dp_rs_alu_bp_count      <= dp_rs_alu_bp_count       + (dut.dp_rs_alu_bp & (dut.rs_alu_sel != '0));
        dp_rs_muldiv_bp_count   <= dp_rs_muldiv_bp_count    + (dut.dp_rs_muldiv_bp & (dut.rs_muldiv_sel != '0));
        dp_rs_br_bp_count       <= dp_rs_br_bp_count        + (dut.dp_rs_br_bp & (dut.rs_br_sel != '0));
        dp_rs_lq_bp_count       <= dp_rs_lq_bp_count        + (dut.dp_rs_lq_bp & (dut.rs_lq_sel != '0));
        dp_rs_sq_bp_count       <= dp_rs_sq_bp_count        + (dut.dp_rs_sq_bp & (dut.rs_sq_sel != '0));
        dp_rs_stall_count       <= dp_rs_stall_count        + dut.dp_rs_stall;

        branch_flush_count      <= branch_flush_count       + (dut.flush & dut.fu_br_inst.cdb_is_br);
        branch_predict_count    <= branch_predict_count     + (dut.fu_br_inst.cdb_is_br & dut.br_rvfi_stuff.commit);
        jalr_flush_count        <= jalr_flush_count         + (dut.flush & dut.fu_br_inst.cdb_is_jalr);
        jalr_predict_count      <= jalr_predict_count       + (dut.fu_br_inst.cdb_is_jalr & dut.br_rvfi_stuff.commit);

        iq_util_max        <= (iq_util_max        > int'(dut.iq_inst.count))                                                ? iq_util_max        : (dut.iq_inst.count);
        ras_util_max       <= (ras_util_max       > int'(dut.ras_inst.top))                                                 ? ras_util_max       : (dut.ras_inst.top);
        br_mask_util_max   <= (br_mask_util_max   > int'(dut.br_mask_inst.count))                                           ? br_mask_util_max   : dut.br_mask_inst.count;
        rs_alu_util_max    <= (rs_alu_util_max    > int'(dut.rs_alu_inst.RS_SIZE - dut.rs_alu_inst.rs_empty_count))         ? rs_alu_util_max    : (dut.rs_alu_inst.RS_SIZE - dut.rs_alu_inst.rs_empty_count);
        rs_muldiv_util_max <= (rs_muldiv_util_max > int'(dut.rs_muldiv_inst.RS_SIZE - dut.rs_muldiv_inst.rs_empty_count))   ? rs_muldiv_util_max : (dut.rs_muldiv_inst.RS_SIZE - dut.rs_muldiv_inst.rs_empty_count);
        rs_br_util_max     <= (rs_br_util_max     > int'(dut.rs_br_inst.RS_SIZE - dut.rs_br_inst.rs_empty_count))           ? rs_br_util_max     : (dut.rs_br_inst.RS_SIZE - dut.rs_br_inst.rs_empty_count);
        rs_lq_util_max     <= (rs_lq_util_max     > int'(dut.rs_lsq_inst.LQ_SIZE - dut.rs_lsq_inst.rs_lq_empty_count))      ? rs_lq_util_max     : (dut.rs_lsq_inst.LQ_SIZE - dut.rs_lsq_inst.rs_lq_empty_count);  
        rs_sq_util_max     <= (rs_sq_util_max     > int'(dut.rs_lsq_inst.SQ_SIZE - dut.rs_lsq_inst.rs_sq_empty_count))      ? rs_sq_util_max     : (dut.rs_lsq_inst.SQ_SIZE - dut.rs_lsq_inst.rs_sq_empty_count);   
        rob_util_max       <= (rob_util_max       > int'(dut.rob_inst.count))                                               ? rob_util_max       : dut.rob_inst.count;
        prf_util_max       <= (prf_util_max       > int'(PRF_SIZE - dut.freelist_inst.count))                               ? prf_util_max       : (PRF_SIZE - dut.freelist_inst.count);

        icache_resp_count  <= icache_resp_count + dut.imem_resp;
        icache_miss_count  <= icache_miss_count + ((dut.icache_inst.b_state == dut.icache_inst.b_alloc) & dut.icache_acc);
        icache_alloc_count <= icache_alloc_count + (dut.arbiter_inst.icache_acc & dut.arbiter_inst.icache_read);
        dcache_resp_count  <= dcache_resp_count + dut.dmem_resp;
        dcache_wb_count    <= dcache_wb_count   + (dut.arbiter_inst.dcache_acc & dut.arbiter_inst.dcache_write);
        dcache_alloc_count <= dcache_alloc_count + (dut.arbiter_inst.dcache_acc & dut.arbiter_inst.dcache_read);
    end

    if (br_mask_count != dut.br_mask_inst.count) begin
        $display("YOUR EBR MASK IS BUGGY");
        $fatal;
    end
    if (mon_itf.halt || mon_itf.error != 0 || dram.error != 0) begin
        $display("");
        $display("Backpressure Counts");
        $display("total_cycles_count      = %0d"     , total_cycles_count);
        $display("imem_bp_count           = %0d"     , imem_bp_count);
        $display("if1_if2_bp_count        = %0d"     , if1_if2_bp_count);
        $display("br_mask_bp_count        = %0d"     , br_mask_bp_count);
        $display("iq_bp_count             = %0d"     , iq_bp_count);
        $display("iq_empty_count          = %0d"     , iq_empty_count);
        $display("id_rn_bp_count          = %0d"     , id_rn_bp_count);
        $display("rn_dp_bp_count          = %0d"     , rn_dp_bp_count);
        $display("fl_bp_count             = %0d"     , fl_bp_count);
        $display("rob_bp_count            = %0d"     , rob_bp_count);
        $display("dp_rs_alu_bp_count      = %0d"     , dp_rs_alu_bp_count);
        $display("dp_rs_muldiv_bp_count   = %0d"     , dp_rs_muldiv_bp_count);
        $display("dp_rs_br_bp_count       = %0d"     , dp_rs_br_bp_count);
        $display("dp_rs_lq_bp_count       = %0d"     , dp_rs_lq_bp_count);
        $display("dp_rs_sq_bp_count       = %0d"     , dp_rs_sq_bp_count);
        $display("dp_rs_stall_count       = %0d"     , dp_rs_stall_count);

        $display("\nBranch Prediction Counts");
        $display("branch_flush_count      = %0d"      , branch_flush_count);
        $display("branch_predict_count    = %0d"      , branch_predict_count);
        $display("jalr_flush_count        = %0d"      , jalr_flush_count);
        $display("jalr_predict_count      = %0d"      , jalr_predict_count);
        $display("branch mispredict rate  = %06.2f%%" , branch_mispredict_rate);
        $display("jalr mispredict rate    = %06.2f%%" , jalr_mispredict_rate);
        $display("overall mispredict rate = %06.2f%%" , overall_mispredict_rate);

        $display("\nCache Stats");
        $display("icache_resp_count       = %0d"     , icache_resp_count);
        $display("icache_miss_count       = %0d"     , icache_miss_count);
        $display("icache_alloc_count      = %0d"     , icache_alloc_count);
        $display("dcache_resp_count       = %0d"     , dcache_resp_count);
        $display("dcache_wb_count         = %0d"     , dcache_wb_count);
        $display("dcache_alloc_count      = %0d"     , dcache_alloc_count);
        $display("icache miss rate        = %06.2f%%", icache_miss_rate);
        $display("icache alloc rate       = %06.2f%%", icache_alloc_rate);
        $display("dcache wb rate          = %06.2f%%", dcache_wb_rate);
        $display("dcache alloc rate       = %06.2f%%", dcache_alloc_rate);
        
        $display("\nMax Utilization Counts");
        $display("iq_util_max             = %0d"     , iq_util_max);
        $display("ras_util_max            = %0d"     , ras_util_max);
        $display("br_mask_util_max        = %0d"     , br_mask_util_max);
        $display("rs_alu_util_max         = %0d"     , rs_alu_util_max);
        $display("rs_muldiv_util_max      = %0d"     , rs_muldiv_util_max);
        $display("rs_br_util_max          = %0d"     , rs_br_util_max);
        $display("rs_lq_util_max          = %0d"     , rs_lq_util_max);
        $display("rs_sq_util_max          = %0d"     , rs_sq_util_max);
        $display("rob_util_max            = %0d"     , rob_util_max);
        $display("prf_util_max            = %0d"     , prf_util_max);

        $display("");
        $finish;
    end
    if (mon_itf.error != 0 || dram.error != 0) begin
        $fatal;
    end
end


`include `RVFI_REFERENCE_FILE
