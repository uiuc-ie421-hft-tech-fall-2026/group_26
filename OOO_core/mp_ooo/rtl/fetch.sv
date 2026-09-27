module fetch  
import rv32im_types::*;
import params::*;
#(

)(
    input logic clk,
    input logic rst,

    output  logic   [31:0]          imem_addr,          
    output  logic                   imem_read,         

    input logic [FETCH_WIDTH-1:0]   imem_rdata,
    input logic imem_resp,
    input logic imem_busy,
    output logic imem_interrupt,

    input logic branch,
    input logic [31:0] br_dst,
    input logic [63:0] br_ord,

    input logic stall,
    
    //To Branch Predictor
    output logic [31:0] pred_pc,           
    output logic pred_req,

    output if1_if2_stage_reg_t if1_if2_stage_reg_n [FRONTEND_WIDTH],
    output if1_if2_pack_reg_t if1_if2_pack_reg_n
);

// assuming 32-byte cache lines (8 instructions) as an example
localparam LINE_BYTES     = CACHE_LINE_SIZE / 8;
localparam INST_PER_LINE  = LINE_BYTES / 4;  // 8
localparam LINE_OFFSET_W  = $clog2(INST_PER_LINE); // 3

logic [31:0] pc, pc_next;
logic [63:0] order, order_next;
logic [31:0] imm [FRONTEND_WIDTH];
logic rst_prev;
logic resp_latch;
logic [FETCH_WIDTH-1:0] rdata_latch;
logic branch_latch;
logic [31:0] br_dst_latch;
logic [63:0] br_ord_latch;
logic br_req_latch;

logic inst_valid [FRONTEND_WIDTH];
logic [31:0] inst [FRONTEND_WIDTH];
logic [31:0] inst_pc[FRONTEND_WIDTH];
logic [31:0] raw_inst [FRONTEND_WIDTH];

// which instruction slot within the cache line does PC point to?
// pc[1:0] is always 00 for aligned instructions
// pc[LINE_OFFSET_W+1 : 2] gives the instruction index within the line
logic [LINE_OFFSET_W-1:0] slot_in_line;
assign slot_in_line = pc[LINE_OFFSET_W+1 : 2];

// how many instructions are left from here to end of line?
logic [LINE_OFFSET_W:0] slots_remaining;
assign slots_remaining = $unsigned((LINE_OFFSET_W+1)'(INST_PER_LINE)) - slot_in_line;

logic [$clog2(FRONTEND_WIDTH):0] pc_inc;             //How many to increment fetch

//Check Boundary
logic boundary_check[FRONTEND_WIDTH];                //Is this instruction before the cacheline boundary
logic [$clog2(FRONTEND_WIDTH):0] boundary_valid;     //How many are valid before the cache boundary

//Check earliest branch/jalr
logic is_br[FRONTEND_WIDTH];
logic is_jalr[FRONTEND_WIDTH];
logic is_auipc[FRONTEND_WIDTH];
logic is_jal[FRONTEND_WIDTH];
logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_br;
logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_br_2; //Invalidate everything from 2nd br
logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jalr; //Invalidate everything post jalr
logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jal;  
logic [$clog2(FRONTEND_WIDTH):0] br2_inv, jalr_inv, jal_inv;
logic [$clog2(FRONTEND_WIDTH):0] earliest_jump_inv;
logic found_earliest_br;
logic found_earliest_br_2;
logic found_earliest_jalr;
logic found_earliest_jal;

//Check invalidation
logic valid_check[FRONTEND_WIDTH];

//Handle JALs
logic jal_redirect;
logic [31:0] jal_target;

always_comb begin
    boundary_valid = '0;
    for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
        boundary_check[i] = ((LINE_OFFSET_W+1)'(i) < slots_remaining);
        boundary_valid = boundary_valid + boundary_check[i];
    end

    for(integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
        raw_inst[i] = resp_latch ? rdata_latch[32*i +: 32] : imem_rdata[32*i +: 32];
        is_br[i]    = boundary_check[i] & (raw_inst[i][6:0] == op_b_br  );
        is_jalr[i]  = boundary_check[i] & (raw_inst[i][6:0] == op_b_jalr);
        is_auipc[i] = boundary_check[i] & (raw_inst[i][6:0] == op_b_auipc);
        is_jal[i] = boundary_check[i] & (raw_inst[i][6:0] == op_b_jal);
    end

    found_earliest_br = '0;
    found_earliest_br_2 = '0;
    found_earliest_jalr = '0;
    found_earliest_jal = '0;
    earliest_jalr = '0;
    earliest_br = '0;
    earliest_br_2 = '0;
    earliest_jal = '0;
    for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
        if (is_br[i]) begin
            if (!found_earliest_br) begin
                found_earliest_br = '1;
                earliest_br = ($clog2(FRONTEND_WIDTH))'(i);
            end else if (!found_earliest_br_2) begin
                found_earliest_br_2 = '1;
                earliest_br_2 = ($clog2(FRONTEND_WIDTH))'(i);
            end
        end else if (is_jalr[i] & !found_earliest_jalr) begin
            found_earliest_jalr = '1;
            earliest_jalr = ($clog2(FRONTEND_WIDTH))'(i);
        end else if (is_jal[i] & !found_earliest_jal) begin
            found_earliest_jal = '1;
            earliest_jal = ($clog2(FRONTEND_WIDTH))'(i);
        end
    end

    earliest_jump_inv = '0;
    jal_redirect = '0;

    br2_inv  = ($clog2(FRONTEND_WIDTH)+1)'(earliest_br_2);
    jalr_inv = ($clog2(FRONTEND_WIDTH)+1)'(earliest_jalr) + 1'b1;
    jal_inv  = ($clog2(FRONTEND_WIDTH)+1)'(earliest_jal)  + 1'b1;

    if (found_earliest_br_2 | found_earliest_jalr | found_earliest_jal) begin
        earliest_jump_inv = ($clog2(FRONTEND_WIDTH)+1)'(unsigned'(FRONTEND_WIDTH));

        if (found_earliest_br_2 && br2_inv < earliest_jump_inv)
            earliest_jump_inv = br2_inv;
        if (found_earliest_jalr && jalr_inv < earliest_jump_inv)
            earliest_jump_inv = jalr_inv;
        if (found_earliest_jal) begin
            if (jal_inv <= earliest_jump_inv) begin
                earliest_jump_inv = jal_inv;
                jal_redirect = '1;
            end
        end
    end

    jal_target = if1_if2_stage_reg_n[earliest_jal].pc_p_imm;
    jal_target[1:0] = '0;

    pc_inc = boundary_valid;
    if (found_earliest_jalr | found_earliest_br_2 | found_earliest_jal) begin
        pc_inc = (earliest_jump_inv < boundary_valid) ? earliest_jump_inv : boundary_valid;
    end

    for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
       valid_check[i] = boundary_check[i] && (!(found_earliest_br_2 | found_earliest_jalr | found_earliest_jal) | (($clog2(FRONTEND_WIDTH)+1)'(i) < earliest_jump_inv));
    end

    pred_req = found_earliest_br & inst_valid[earliest_br];
    pred_pc = inst_pc[earliest_br];
end

assign imem_addr = (!rst_prev && (imem_resp | resp_latch | branch | branch_latch)) ? pc_next : pc;

always_comb begin
    if (branch | branch_latch) begin
        pc_next    = branch ? br_dst : br_dst_latch;
        order_next = branch ? br_ord : br_ord_latch;
    end else if (jal_redirect) begin
        pc_next    = jal_target;
        order_next = order + pc_inc;
    end else begin
        pc_next    = pc + 4*pc_inc;
        order_next = order + pc_inc;
    end
end

always_ff @ (posedge clk) begin 
    if (rst) begin
        pc    <= 32'haaaaa000;
        order <= '0;
    end else if (((imem_resp | resp_latch) & !stall & !imem_busy) | branch) begin
        pc    <= pc_next;
        order <= order_next;
    end

    rst_prev <= rst;

    //EdgeCase: resp while stall_fetch
    if (rst) begin
        resp_latch <= '0;
        rdata_latch <= '0;
    end else if (imem_resp & (stall | imem_busy)) begin
        resp_latch <= '1;
        rdata_latch <= imem_rdata;
    end else if (!stall & !imem_busy) begin
        resp_latch <= '0;
    end

    if (rst) begin
        br_req_latch <= '0;
    end else if (branch & (imem_busy | stall)) begin
        br_req_latch <= '1;
    end else if (!imem_busy) begin
        br_req_latch <= '0;
    end
end

//Handle imem_read
always_comb begin
    if (rst | stall | imem_busy) imem_read = '0;
    else if ((rst_prev & !rst) | imem_resp | resp_latch | branch | br_req_latch) imem_read = '1;
    else imem_read = '0;

    imem_interrupt = imem_read & (branch | br_req_latch);
end

//Handle branch
always_ff @ (posedge clk) begin
    if (rst) branch_latch <= '0;
    else if (branch) branch_latch <= (imem_busy | stall);
    else if (branch_latch & imem_resp & !stall) branch_latch <= '0;

    if (rst) br_dst_latch <= '0;
    else if (branch) br_dst_latch <= br_dst;

    if (rst) br_ord_latch <= '0;
    else if (branch) br_ord_latch <= br_ord;
end

always_comb begin
    for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
        inst_valid[i] = rst ? '0 : ((imem_resp | resp_latch) & !branch_latch & !branch & !imem_busy & !br_req_latch) & valid_check[i];
        inst[i] = inst_valid[i] ? raw_inst[i] : '0;
        
        inst_pc[i] = pc + (i*4);
    end
end

//Assign Stage Registers
always_comb begin
    
    for (integer unsigned s = 0; s < FRONTEND_WIDTH; s++) begin
        if1_if2_stage_reg_n[s].pc = inst_pc[s];
        if1_if2_stage_reg_n[s].order = order + s;
        if1_if2_stage_reg_n[s].inst_valid = inst_valid[s];
        if1_if2_stage_reg_n[s].inst = inst[s];
        if1_if2_stage_reg_n[s].pc_p_imm = inst_pc[s] + imm[s];
        if1_if2_stage_reg_n[s].is_br = is_br[s];
        if1_if2_stage_reg_n[s].is_jalr = is_jalr[s];
    end
    for (integer unsigned s = 0; s < $unsigned(FRONTEND_WIDTH-1); s++) begin
        if1_if2_stage_reg_n[s].pc_next = inst_pc[s+1];
    end
    if1_if2_stage_reg_n[FRONTEND_WIDTH-1].pc_next = inst_pc[FRONTEND_WIDTH-1] + 32'd4;

    if1_if2_pack_reg_n.earliest_br      = inst_valid[0] ? earliest_br : '0;
    if1_if2_pack_reg_n.earliest_jalr    = inst_valid[0] ? earliest_jalr : '0;
    if1_if2_pack_reg_n.earliest_jal     = inst_valid[0] ? earliest_jal : '0;
    if1_if2_pack_reg_n.br_exists        = inst_valid[0] ? found_earliest_br : '0;
    if1_if2_pack_reg_n.jalr_exists      = inst_valid[0] ? found_earliest_jalr : '0;
    if1_if2_pack_reg_n.jal_exists       = inst_valid[0] ? found_earliest_jal : '0;
end

//Aliases
always_comb begin
    for (integer unsigned s = 0; s < FRONTEND_WIDTH; s++) begin
        imm[s] = '0;
        if (is_br[s]) begin
            imm[s] = {{20{inst[s][31]}}, inst[s][7], inst[s][30:25], inst[s][11:8], 1'b0};
        end else if (is_jal[s]) begin
            imm[s] = {{12{inst[s][31]}}, inst[s][19:12], inst[s][20], inst[s][30:21], 1'b0};
        end else if (is_auipc[s]) begin
            imm[s] = {inst[s][31:12], 12'h000};
        end
    end
end

endmodule
