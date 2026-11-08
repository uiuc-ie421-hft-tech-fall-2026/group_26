// module top_tb

// timeunit 1ps;
// timeprecision 1ps;

// import params::*;
// (
//     input logic clk,
//     input logic rst,
//     output  logic   dump_on
// );
// assign dump_on = monitor.dump_on;
// `include "top_tb.svh"
// // DRAM interface
// dram_if dram(.clk(clk), .rst(rst));

// //RVFI Monitor
// mon_itf #(.CHANNELS(`RVFI_CHANNELS)) mon_itf(.clk(clk), .rst(rst));
// monitor  #(
//     .CHANNELS       (`RVFI_CHANNELS),
//     .SPIKE_DPI      (1),
//     .RISCV_FORMAL   (1),
//     .UNKNOWN_SIGNALS(1),
//     .COMMIT_LOG     (1),
//     .ROI            (1)
// ) monitor(.itf(mon_itf)); // Set SPIKE_DPI to 0 if using random_tb.

// // DUT
// cpu dut(
//     .clk            (clk),
//     .rst            (rst),
//     .dram_addr      (dram.addr),
//     .dram_read      (dram.read),
//     .dram_write     (dram.write),
//     .dram_wdata     (dram.wdata),
//     .dram_ready     (dram.ready),
//     .dram_raddr     (dram.raddr),
//     .dram_rdata     (dram.rdata),
//     .dram_rvalid    (dram.rvalid)
// );

// // Memory model
// memory_model memory_model(
//     .clk(clk),
//     .dram_clk(dram_clk),
//     .rst(rst),
//     .dram_if(dram.dram)
// );

// logic [PRF_DEPTH_LOG2-1:0] rrf_mapping[32];
// logic [31:0] rrf_data[32];

// always_comb begin
//     rrf_mapping[0] = '0;
//     rrf_data[0] = '0;
//     for (integer unsigned i = 1; i < 32; i++) begin
//         rrf_mapping[i] = dut.rrf_inst.data[i];
//         rrf_data[i] = dut.prf_inst.data[rrf_mapping[i]];
//     end
// end

// //Used to detect errors in branch mask unit
// logic [$clog2(BR_MASK_LEN):0] br_mask_count;
// always_comb begin
//     br_mask_count = '0;
//     for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
//         br_mask_count = br_mask_count + dut.br_mask_inst.mask_array[i];
//     end
// end

// //Count total cycles
// int total_cycles_count;

// //Count how many cycles we are backpressuring
// //To identify bottlenecks
// int if1_if2_bp_count;
// int br_mask_bp_count;
// int iq_bp_count;
// int id_rn_bp_count;
// int rn_dp_bp_count;
// int rob_bp_count;
// int dp_rs_alu_bp_count;
// int dp_rs_muldiv_bp_count;
// int dp_rs_br_bp_count;
// int dp_rs_lq_bp_count;
// int dp_rs_sq_bp_count;
// int dp_rs_stall_count;

// //Check fetch wait count and hit rate 
// int imem_bp_count;

// //Check mispredictions
// int branch_flush_count;
// int branch_predict_count;
// int jalr_flush_count;
// int jalr_predict_count;
// real branch_mispredict_rate;
// real jalr_mispredict_rate;
// real overall_mispredict_rate;

// always_comb begin
//     if (branch_flush_count != 0) begin
//         branch_mispredict_rate = (branch_flush_count * 100.0) / branch_predict_count;
//     end else begin
//         branch_mispredict_rate = 0.0;
//     end

//     if (jalr_flush_count != 0) begin
//         jalr_mispredict_rate = (jalr_flush_count * 100.0) / jalr_predict_count;
//     end else begin
//         jalr_mispredict_rate = 0.0;
//     end

//     if ((branch_flush_count + jalr_flush_count) != 0) begin
//         overall_mispredict_rate = ((branch_flush_count + jalr_flush_count)  * 100.0) / (branch_predict_count + jalr_predict_count);
//     end else begin
//         overall_mispredict_rate = 0.0;
//     end
// end

// //Check Utilization Rate
// int iq_util_max;
// int br_mask_util_max;
// int rs_alu_util_max;
// int rs_muldiv_util_max;
// int rs_br_util_max;
// int rs_lq_util_max;
// int rs_sq_util_max;
// int rob_util_max;
// int prf_util_max;

// //Check Cache Stats
// int icache_hit_count, icache_phit_count, icache_chit_count, icache_miss_count;
// int dcache_hit_count, dcache_miss_count;

// //TODO: Add max alu fu utilization per cycle

// always @(posedge clk) begin
//     if (rst) begin
//         total_cycles_count      <= '0;
//         imem_bp_count           <= '0;
//         if1_if2_bp_count        <= '0;
//         br_mask_bp_count        <= '0;
//         iq_bp_count             <= '0;
//         id_rn_bp_count          <= '0;
//         rn_dp_bp_count          <= '0;
//         rob_bp_count            <= '0;
//         dp_rs_alu_bp_count      <= '0;
//         dp_rs_muldiv_bp_count   <= '0;
//         dp_rs_br_bp_count       <= '0;
//         dp_rs_lq_bp_count       <= '0;
//         dp_rs_sq_bp_count       <= '0;
//         dp_rs_stall_count       <= '0;
//         branch_flush_count      <= '0;
//         branch_predict_count    <= '0;
//         jalr_flush_count        <= '0;
//         jalr_predict_count      <= '0;
//         iq_util_max             <= '0;
//         br_mask_util_max        <= '0;        
//         rs_alu_util_max         <= '0;    
//         rs_muldiv_util_max      <= '0;        
//         rs_br_util_max          <= '0;    
//         rs_lq_util_max          <= '0;    
//         rs_sq_util_max          <= '0;    
//         rob_util_max            <= '0;
//         prf_util_max            <= 32;  
//         icache_hit_count        <= '0;
//         icache_phit_count       <= '0;
//         icache_chit_count       <= '0;
//         icache_miss_count       <= '0;
//         dcache_hit_count        <= '0;
//         dcache_miss_count       <= '0;
//     end else begin
//         total_cycles_count      <= total_cycles_count       + !rst;
//         imem_bp_count           <= imem_bp_count            + (!rst & !dut.imem_resp & !dut.imem_read);
//         if1_if2_bp_count        <= if1_if2_bp_count         + dut.if1_if2_bp;
//         br_mask_bp_count        <= br_mask_bp_count         + dut.br_mask_bp;
//         iq_bp_count             <= iq_bp_count              + dut.iq_bp;
//         id_rn_bp_count          <= id_rn_bp_count           + dut.id_rn_bp;
//         rn_dp_bp_count          <= rn_dp_bp_count           + dut.rn_dp_bp;
//         rob_bp_count            <= rob_bp_count             + dut.rob_bp;
//         dp_rs_alu_bp_count      <= dp_rs_alu_bp_count       + dut.dp_rs_alu_bp;
//         dp_rs_muldiv_bp_count   <= dp_rs_muldiv_bp_count    + dut.dp_rs_muldiv_bp;
//         dp_rs_br_bp_count       <= dp_rs_br_bp_count        + dut.dp_rs_br_bp;
//         dp_rs_lq_bp_count       <= dp_rs_lq_bp_count        + dut.dp_rs_lq_bp;
//         dp_rs_sq_bp_count       <= dp_rs_sq_bp_count        + dut.dp_rs_sq_bp;
//         dp_rs_stall_count       <= dp_rs_stall_count        + dut.dp_rs_stall;

//         branch_flush_count      <= branch_flush_count       + (dut.flush & dut.fu_br_inst.is_branch);
//         branch_predict_count    <= branch_predict_count     + (dut.fu_br_inst.is_branch & dut.br_rs_fu_stage_reg_n[0].rvfi_stuff.commit);
//         jalr_flush_count        <= jalr_flush_count         + (dut.flush & dut.fu_br_inst.is_jalr);
//         jalr_predict_count      <= jalr_predict_count       + (dut.fu_br_inst.is_jalr & dut.br_rs_fu_stage_reg_n[0].rvfi_stuff.commit);

//         iq_util_max        <= (iq_util_max        > int'(dut.iq_inst.head - dut.iq_inst.tail))                              ? iq_util_max        : (dut.iq_inst.head - dut.iq_inst.tail);
//         br_mask_util_max   <= (br_mask_util_max   > int'(dut.br_mask_inst.count))                                           ? br_mask_util_max   : dut.br_mask_inst.count;
//         rs_alu_util_max    <= (rs_alu_util_max    > int'(dut.rs_alu_inst.RS_SIZE - dut.rs_alu_inst.rs_empty_count))         ? rs_alu_util_max    : (dut.rs_alu_inst.RS_SIZE - dut.rs_alu_inst.rs_empty_count);
//         rs_muldiv_util_max <= (rs_muldiv_util_max > int'(dut.rs_muldiv_inst.RS_SIZE - dut.rs_muldiv_inst.rs_empty_count))   ? rs_muldiv_util_max : (dut.rs_muldiv_inst.RS_SIZE - dut.rs_muldiv_inst.rs_empty_count);
//         rs_br_util_max     <= (rs_br_util_max     > int'(dut.rs_br_inst.RS_SIZE - dut.rs_br_inst.rs_empty_count))           ? rs_br_util_max     : (dut.rs_br_inst.RS_SIZE - dut.rs_br_inst.rs_empty_count);
//         rs_lq_util_max     <= (rs_lq_util_max     > int'(dut.rs_mem_inst.LQ_SIZE - dut.rs_mem_inst.rs_lq_empty_count))      ? rs_lq_util_max     : (dut.rs_mem_inst.LQ_SIZE - dut.rs_mem_inst.rs_lq_empty_count);  
//         rs_sq_util_max     <= (rs_sq_util_max     > int'(dut.rs_mem_inst.SQ_SIZE - dut.rs_mem_inst.rs_sq_empty_count))      ? rs_sq_util_max     : (dut.rs_mem_inst.SQ_SIZE - dut.rs_mem_inst.rs_sq_empty_count);   
//         rob_util_max       <= (rob_util_max       > int'(dut.rob_inst.count))                                               ? rob_util_max       : dut.rob_inst.count;
//         prf_util_max       <= (prf_util_max       > int'(dut.prf_inst.PRF_SIZE - dut.freelist_inst.count))                  ? prf_util_max       : (dut.prf_inst.PRF_SIZE - dut.freelist_inst.count);

//         // icache_hit_count        <= icache_hit_count  + (dut.icache_inst.f_state == f_tag & (dut.icache_inst.hit | dut.icache_inst.pfetch_hit) & dut.icache_inst.ufp_resp);
//         // icache_phit_count       <= icache_phit_count + (dut.icache_inst.f_state == f_tag & dut.icache_inst.pfetch_hit & dut.icache_inst.ufp_resp);
//         // icache_chit_count       <= icache_chit_count + (dut.icache_inst.f_state == f_tag & dut.icache_inst.hit & dut.icache_inst.ufp_resp);
//         // icache_miss_count       <= icache_miss_count + (dut.icache_inst.f_state == f_tag & !pfetch_hit & !hit);
//         // dcache_hit_count        <= dcache_hit_count  + '0;
//         // dcache_miss_count       <= dcache_miss_count + '0;
//     end

//     if (br_mask_count != dut.br_mask_inst.count) begin
//         $display("YOUR EBR MASK IS BUGGY");
//         $fatal;
//     end
//     if (mon_itf.halt || mon_itf.error != 0 || dram.error != 0) begin
//         $display("");
//         $display("Backpressure Counts");
//         $display("total_cycles_count      = %0d"     , total_cycles_count);
//         $display("imem_bp_count           = %0d"     , imem_bp_count);
//         $display("if1_if2_bp_count        = %0d"     , if1_if2_bp_count);
//         $display("br_mask_bp_count        = %0d"     , br_mask_bp_count);
//         $display("iq_bp_count             = %0d"     , iq_bp_count);
//         $display("id_rn_bp_count          = %0d"     , id_rn_bp_count);
//         $display("rn_dp_bp_count          = %0d"     , rn_dp_bp_count);
//         $display("rob_bp_count            = %0d"     , rob_bp_count);
//         $display("dp_rs_alu_bp_count      = %0d"     , dp_rs_alu_bp_count);
//         $display("dp_rs_muldiv_bp_count   = %0d"     , dp_rs_muldiv_bp_count);
//         $display("dp_rs_br_bp_count       = %0d"     , dp_rs_br_bp_count);
//         $display("dp_rs_lq_bp_count       = %0d"     , dp_rs_lq_bp_count);
//         $display("dp_rs_sq_bp_count       = %0d"     , dp_rs_sq_bp_count);
//         $display("dp_rs_stall_count       = %0d"     , dp_rs_stall_count);

//         $display("\nBranch Prediction Counts");
//         $display("branch_flush_count      = %0d"      , branch_flush_count);
//         $display("branch_predict_count    = %0d"      , branch_predict_count);
//         $display("jalr_flush_count        = %0d"      , jalr_flush_count);
//         $display("jalr_predict_count      = %0d"      , jalr_predict_count);
//         $display("branch mispredict rate  = %06.2f%%" , branch_mispredict_rate);
//         $display("jalr mispredict rate    = %06.2f%%" , jalr_mispredict_rate);
//         $display("overall mispredict rate = %06.2f%%" , overall_mispredict_rate);
        
//         $display("\nMax Utilization Counts");
//         $display("iq_util_max             = %0d"     , iq_util_max);
//         $display("br_mask_util_max        = %0d"     , br_mask_util_max);
//         $display("rs_alu_util_max         = %0d"     , rs_alu_util_max);
//         $display("rs_muldiv_util_max      = %0d"     , rs_muldiv_util_max);
//         $display("rs_br_util_max          = %0d"     , rs_br_util_max);
//         $display("rs_lq_util_max          = %0d"     , rs_lq_util_max);
//         $display("rs_sq_util_max          = %0d"     , rs_sq_util_max);
//         $display("rob_util_max            = %0d"     , rob_util_max);
//         $display("prf_util_max            = %0d"     , prf_util_max);

//         $display("");
//         $finish;
//     end
//     if (mon_itf.error != 0 || dram.error != 0) begin
//         $fatal;
//     end
// end


// `include `RVFI_REFERENCE_FILE

// endmodule


module top_tb
(
    input   logic   clk,
    input   logic   rst,
    output  logic   dump_on
);

timeunit 1ps;
timeprecision 1ps;

import params::*;

assign dump_on = monitor.dump_on;

`include "top_tb.svh"

endmodule

