module rs_alu_2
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
    input logic cdb_valid [CDB_NUM-1],
    input logic [PRF_DEPTH_LOG2-1:0] cdb_rd_p_addr[CDB_NUM-1],
    input logic [31:0] cdb_rd_data [CDB_NUM-1],
    
    // To Physical Register File
    output logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr[FU_NUM],
    output logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr[FU_NUM],
    input logic [31:0] prf_rs1_data[FU_NUM], 
    input logic [31:0] prf_rs2_data[FU_NUM],

    // Backpressure
    output logic dp_rs_bp,
    input logic dp_rs_stall,

    //Flushing Logic
    input logic flush,
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    //Committing Mask Logic
    input logic [BR_MASK_LEN-1:0] mask_clear,

    //Alu Forwarding
    output logic alu_fwd_valid [FU_NUM],
    output logic [PRF_DEPTH_LOG2-1:0] alu_fwd_p_addr [FU_NUM],

    // Stage Reg
    input dp_res_stage_reg_t dp_res_stage_reg[BACKEND_WIDTH],
    output rs_fu_stage_reg_t rs_fu_stage_reg_n[FU_NUM]
);

    localparam RS_SIZE = 1 << RS_DEPTH_LOG2;
    
    dp_res_stage_reg_t rs_entries [RS_SIZE];
    
    logic [$clog2(BACKEND_WIDTH+1)-1:0] rs_sel_count;
    always_comb begin
        rs_sel_count = '0;
        for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
            rs_sel_count = rs_sel_count + rs_sel[i];
        end
    end

    logic [RS_DEPTH_LOG2-1 : 0] rs_entry_sel[BACKEND_WIDTH];
    logic                       rs_entry_valid [BACKEND_WIDTH];
    logic [RS_DEPTH_LOG2-1 : 0] rs_evict_sel[FU_NUM];
    logic                       rs_evict_valid [FU_NUM];
    logic [RS_DEPTH_LOG2   : 0] rs_empty_count;

    assign dp_rs_bp = rs_empty_count < (RS_DEPTH_LOG2+1)'(rs_sel_count);

    // =========================================================================
    // Registered select results — pipeline cut between select and PRF read
    // =========================================================================
    logic [PRF_DEPTH_LOG2-1:0] rs1_p_addr_r[FU_NUM];
    logic [PRF_DEPTH_LOG2-1:0] rs2_p_addr_r[FU_NUM];
    logic                      evict_valid_r[FU_NUM];
    monitor_struct_t           evict_rvfi_r[FU_NUM];
    logic [2:0]                evict_fu_op_r[FU_NUM];
    logic                      evict_fu_out_sel_r[FU_NUM];
    logic                      evict_fu_in1_r[FU_NUM];
    logic                      evict_fu_in2_r[FU_NUM];
    logic [31:0]               evict_imm_r[FU_NUM];
    logic [PRF_DEPTH_LOG2-1:0] evict_rd_p_addr_r[FU_NUM];
    logic [ROB_DEPTH_LOG2:0]   evict_rob_addr_r[FU_NUM];
    logic                      evict_prediction_r[FU_NUM];
    logic [31:0]               evict_prediction_target_r[FU_NUM];
    logic [BR_MASK_LEN-1:0]    evict_br_mask_r[FU_NUM];
    logic [$clog2(BR_MASK_LEN):0] evict_mask_addr_r[FU_NUM];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer unsigned f = 0; f < FU_NUM; f++) begin
                rs1_p_addr_r[f]            <= '0;
                rs2_p_addr_r[f]            <= '0;
                evict_valid_r[f]           <= '0;
                evict_rvfi_r[f]            <= '0;
                evict_fu_op_r[f]           <= '0;
                evict_fu_out_sel_r[f]      <= '0;
                evict_fu_in1_r[f]          <= '0;
                evict_fu_in2_r[f]          <= '0;
                evict_imm_r[f]             <= '0;
                evict_rd_p_addr_r[f]       <= '0;
                evict_rob_addr_r[f]        <= '0;
                evict_prediction_r[f]      <= '0;
                evict_prediction_target_r[f] <= '0;
                evict_br_mask_r[f]         <= '0;
                evict_mask_addr_r[f]       <= '0;
            end
        end else begin
            for (integer unsigned f = 0; f < FU_NUM; f++) begin
                evict_valid_r[f]           <= rs_evict_valid[f] & rs_entries[rs_evict_sel[f]].rvfi_stuff.commit;
                evict_br_mask_r[f]         <= rs_entries[rs_evict_sel[f]].br_mask & mask_clear;
                if(rs_evict_valid[f])begin
                    rs1_p_addr_r[f]            <= rs_entries[rs_evict_sel[f]].rs1_p_addr;
                    rs2_p_addr_r[f]            <= rs_entries[rs_evict_sel[f]].rs2_p_addr;
                    evict_rvfi_r[f]            <= rs_entries[rs_evict_sel[f]].rvfi_stuff;
                    evict_fu_op_r[f]           <= rs_entries[rs_evict_sel[f]].fu_op;
                    evict_fu_out_sel_r[f]      <= rs_entries[rs_evict_sel[f]].fu_out_sel;
                    evict_fu_in1_r[f]          <= rs_entries[rs_evict_sel[f]].fu_in1;
                    evict_fu_in2_r[f]          <= rs_entries[rs_evict_sel[f]].fu_in2;
                    evict_imm_r[f]             <= rs_entries[rs_evict_sel[f]].imm;
                    evict_rd_p_addr_r[f]       <= rs_entries[rs_evict_sel[f]].rd_p_addr;
                    evict_rob_addr_r[f]        <= rs_entries[rs_evict_sel[f]].rob_addr;
                    evict_prediction_r[f]      <= rs_entries[rs_evict_sel[f]].prediction;
                    evict_prediction_target_r[f] <= rs_entries[rs_evict_sel[f]].prediction_target;
                    evict_mask_addr_r[f]       <= rs_entries[rs_evict_sel[f]].mask_addr;    
                end
                // Flush squashes the registered stage
                if (flush & rs_entries[rs_evict_sel[f]].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                    evict_valid_r[f] <= '0;
                end
            end
        end
    end

    // =========================================================================
    // PRF addresses come from registered select — PRF reads combinationally
    // =========================================================================
    always_comb begin
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs1_p_addr[f] = rs1_p_addr_r[f];
            rs2_p_addr[f] = rs2_p_addr_r[f];
        end
    end

    // =========================================================================
    // Output stage reg: registered entry data + combinational PRF data
    // Goes straight into ALU (no FU input register)
    // =========================================================================
    logic [31:0] rs1_bypassed[FU_NUM];
    logic [31:0] rs2_bypassed[FU_NUM];
    logic [31:0] rs1_cdb_data[FU_NUM];
    logic [31:0] rs2_cdb_data[FU_NUM];
    logic        rs1_cdb_hit [FU_NUM];
    logic        rs2_cdb_hit [FU_NUM];
    always_comb begin
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs1_cdb_data[f] = cdb_rd_data[0];
            rs2_cdb_data[f] = cdb_rd_data[0];
            rs1_cdb_hit[f]  = '0;
            rs2_cdb_hit[f]  = '0;
            for (integer unsigned j = 0; j < unsigned'(FU_ALU_NUM); j++) begin
                if (cdb_valid[j] && cdb_rd_p_addr[j] == rs1_p_addr_r[f] && rs1_p_addr_r[f] != '0) begin
                    rs1_cdb_data[f] = cdb_rd_data[j];
                    rs1_cdb_hit[f]  = 1'b1;
                end
                if (cdb_valid[j] && cdb_rd_p_addr[j] == rs2_p_addr_r[f] && rs2_p_addr_r[f] != '0) begin
                    rs2_cdb_data[f] = cdb_rd_data[j];
                    rs2_cdb_hit[f]  = 1'b1;
                end
            end

            rs_fu_stage_reg_n[f].rvfi_stuff          = evict_rvfi_r[f];
            rs_fu_stage_reg_n[f].rvfi_stuff.commit   = evict_valid_r[f];
            rs1_bypassed[f] = rs1_cdb_hit[f] ? rs1_cdb_data[f] : prf_rs1_data[f];
            rs2_bypassed[f] = rs2_cdb_hit[f] ? rs2_cdb_data[f] : prf_rs2_data[f];
            rs_fu_stage_reg_n[f].rvfi_stuff.rs1_data = rs1_bypassed[f];
            rs_fu_stage_reg_n[f].rvfi_stuff.rs2_data = rs2_bypassed[f];
            rs_fu_stage_reg_n[f].fu_op               = evict_fu_op_r[f];
            rs_fu_stage_reg_n[f].fu_out_sel          = evict_fu_out_sel_r[f];
            rs_fu_stage_reg_n[f].a                   = evict_fu_in1_r[f] == alu_in1_pc ? evict_rvfi_r[f].pc : rs1_bypassed[f];
            rs_fu_stage_reg_n[f].b                   = evict_fu_in2_r[f] == alu_in2_imm ? evict_imm_r[f] : rs2_bypassed[f];
            rs_fu_stage_reg_n[f].rd_p_addr           = evict_valid_r[f] ? evict_rd_p_addr_r[f] : '0;
            rs_fu_stage_reg_n[f].rob_addr            = evict_valid_r[f] ? evict_rob_addr_r[f] : '0;
            rs_fu_stage_reg_n[f].prediction          = evict_prediction_r[f];
            rs_fu_stage_reg_n[f].prediction_target   = evict_prediction_target_r[f];
            rs_fu_stage_reg_n[f].br_mask             = evict_br_mask_r[f];
            rs_fu_stage_reg_n[f].mask_addr           = evict_mask_addr_r[f];
        end
    end

    // =========================================================================
    // RS entry storage — unchanged
    // =========================================================================
    always_ff @ (posedge clk) begin
        if (rst) begin 
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                rs_entries[i] <= '0;
            end
        end else begin
            for (integer unsigned f = 0; f < FU_NUM; f++) begin
                if (rs_evict_valid[f]) begin
                    rs_entries[rs_evict_sel[f]].rvfi_stuff.commit <= '0;
                end
            end
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if(rs_entries[i].rvfi_stuff.commit)begin // Only update entries that are valid to save power
                    for (integer unsigned j = 0; j < unsigned'(CDB_NUM-1); j++) begin
                        if (cdb_rd_p_addr[j] == rs_entries[i].rs1_p_addr & rs_entries[i].rvfi_stuff.commit & cdb_valid[j]) begin
                            rs_entries[i].rs1_v <= '1;
                        end
                        if (cdb_rd_p_addr[j] == rs_entries[i].rs2_p_addr & rs_entries[i].rvfi_stuff.commit & cdb_valid[j]) begin
                            rs_entries[i].rs2_v <= '1;
                        end
                    end
                end
            end
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if(rs_entries[i].rvfi_stuff.commit)begin // Only update entries that are valid to save power
                    rs_entries[i].br_mask <= rs_entries[i].br_mask & mask_clear;
                end
            end

            for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
                if (rs_entry_valid[s] & !dp_rs_stall & !flush) begin
                    rs_entries[rs_entry_sel[s]] <= dp_res_stage_reg[s];
                end
            end

            if (flush) begin
                for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                    if (rs_entries[i].br_mask[flush_addr[$clog2(BR_MASK_LEN)-1:0]]) begin
                        rs_entries[i].rvfi_stuff.commit <= '0;
                    end
                end
            end
        end
    end



    // =========================================================================
    // Insertion select
    // =========================================================================

    // Precompute scan indices: evict_scan_idx[f][k] is the k-th entry FU f checks
    localparam CHUNK = RS_SIZE / BACKEND_WIDTH;
    localparam HALF  = CHUNK / 2;

    logic [RS_DEPTH_LOG2-1:0] entry_scan_idx [BACKEND_WIDTH][RS_SIZE];
    logic [RS_DEPTH_LOG2-1:0] scan_base;
    logic [RS_DEPTH_LOG2-1:0] scan_local;
    logic [RS_DEPTH_LOG2-1:0] scan_offset;

    always_comb begin
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                scan_base   = RS_DEPTH_LOG2'(((i / unsigned'(CHUNK) + s) % unsigned'(BACKEND_WIDTH)) * unsigned'(CHUNK));
                scan_local  = RS_DEPTH_LOG2'(i % unsigned'(CHUNK));
                scan_offset = scan_local[0] ? RS_DEPTH_LOG2'((scan_local >> 1) + unsigned'(HALF))
                                            : RS_DEPTH_LOG2'(scan_local >> 1);
                entry_scan_idx[s][i] = RS_DEPTH_LOG2'((scan_base + scan_offset) % unsigned'(RS_SIZE));
            end
        end
    end

    logic rs_entry_claimed [RS_SIZE];
    always_comb begin
        for (integer i = 0; i < RS_SIZE; i++)
            rs_entry_claimed[i] = '0;
        
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            rs_entry_sel[s] = '0;
            rs_entry_valid[s] = '0;
            for (integer unsigned i = 0; i < RS_SIZE; i++) begin
                if (!rs_entries[entry_scan_idx[s][i]].rvfi_stuff.commit && !rs_entry_claimed[entry_scan_idx[s][i]] && !rs_entry_valid[s] && rs_sel[s]) begin
                    rs_entry_sel[s] = entry_scan_idx[s][i];
                    rs_entry_claimed[entry_scan_idx[s][i]] = '1;
                    rs_entry_valid[s]   = '1;
                end 
            end
        end

        rs_empty_count = '0;
        for (integer unsigned i = 0; i < RS_SIZE; i++)
            if (!rs_entries[i].rvfi_stuff.commit) rs_empty_count = rs_empty_count + 1'b1;
    end

    // =========================================================================
    // Eviction select — with CDB forwarding
    // =========================================================================
    logic rs_entry_evicted [RS_SIZE];
    logic rs1_ready [RS_SIZE];
    logic rs2_ready [RS_SIZE];
    always_comb begin
        for (integer unsigned i = 0; i < RS_SIZE; i++) begin
            rs1_ready[i] = rs_entries[i].rs1_v;
            rs2_ready[i] = rs_entries[i].rs2_v;
            // CDB wakeup
            for (integer unsigned j = 0; j < unsigned'(CDB_NUM-1); j++) begin
                if (cdb_valid[j] && cdb_rd_p_addr[j] == rs_entries[i].rs1_p_addr)
                    rs1_ready[i] = 1'b1;
                if (cdb_valid[j] && cdb_rd_p_addr[j] == rs_entries[i].rs2_p_addr)
                    rs2_ready[i] = 1'b1;
            end

            // Early wakeup from registered evict stage
            for (integer unsigned f = 0; f < FU_NUM; f++) begin
                if (evict_valid_r[f] && evict_rd_p_addr_r[f] == rs_entries[i].rs1_p_addr)
                    rs1_ready[i] = 1'b1;
                if (evict_valid_r[f] && evict_rd_p_addr_r[f] == rs_entries[i].rs2_p_addr)
                    rs2_ready[i] = 1'b1;
            end
        end
    end

    //Forwarding block
    always_comb begin
        for (integer unsigned i = 0; i < FU_NUM; i++) begin
            alu_fwd_valid[i] = evict_valid_r[i];
            alu_fwd_p_addr[i] = evict_rd_p_addr_r[i];
        end
    end

    logic evict_ready[RS_SIZE];
    always_comb begin
        for (integer unsigned k = 0; k < RS_SIZE; k++) begin
            evict_ready[k] = rs_entries[k].rvfi_stuff.commit && rs1_ready[k] && rs2_ready[k];
        end
    end

    // =========================================================================
    // Parallel priority encoders with staggered start offsets
    // =========================================================================

    // Precompute scan indices: evict_scan_idx[f][k] is the k-th entry FU f checks
    logic [RS_DEPTH_LOG2-1:0] evict_scan_idx [FU_NUM][RS_SIZE];
    always_comb begin
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            for (integer unsigned k = 0; k < RS_SIZE; k++) begin
                evict_scan_idx[f][k] = unsigned'(RS_DEPTH_LOG2'((k + f * unsigned'(RS_SIZE / FU_NUM)) % unsigned'(RS_SIZE)));
            end
        end
    end

    // Each FU scans half of RS starting from its staggered offset
    always_comb begin
        for (integer unsigned f = 0; f < FU_NUM; f++) begin
            rs_evict_sel[f]   = '0;
            rs_evict_valid[f] = '0;
            for (integer unsigned k = 0; k < unsigned'(RS_SIZE / FU_NUM); k++) begin  // was RS_SIZE
                if (evict_ready[evict_scan_idx[f][k]] && !rs_evict_valid[f]) begin
                    rs_evict_sel[f]   = evict_scan_idx[f][k];
                    rs_evict_valid[f] = '1;
                end
            end
        end
    end

endmodule

