module fetch2
    import params::*;
    import rv32im_types::*;
#(
    
)(
    input logic clk,
    input logic rst,

    // From Branch Predictor
    input logic [1:0]                pht_counter,
    input logic [PHT_DEPTH_LOG2-1:0] pht_index,

    //To Return Address Stack
    input logic ras_empty,
    input logic [31:0] ras_dst,
    output logic ras_pop,
    output logic ras_push,
    output logic [31:0] ras_pcp4,
    output logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jump,

    //New branch destination
    output logic [31:0] fetch_dst, // goes to the i-cache
    output logic [63:0] fetch_ord,
    output logic if2_jump,

    //To Branch Mask unit
    input  logic [BR_MASK_LEN-1:0] br_mask[FRONTEND_WIDTH],
    output logic [FRONTEND_WIDTH-1:0] br_mask_req,
    input  logic [$clog2(BR_MASK_LEN):0] mask_addr[FRONTEND_WIDTH],
    
    //Backpressure
    input logic br_mask_bp,         //Branch Mask is full
    input logic iq_bp,              //Instruction queue is full
    output logic if1_if2_bp,        //Send to fetch1

    // To Instruction Queue
    output logic [FRONTEND_WIDTH-1:0] iq_queue,

    // Flush
    input logic flush,
    
    // Input from Fetch1
    input if1_if2_stage_reg_t if1_if2_stage_reg [FRONTEND_WIDTH],
    input if1_if2_pack_reg_t  if1_if2_pack_reg,

    // Output to Decode
    output if2_id_stage_reg_t if2_id_stage_reg_n [FRONTEND_WIDTH]
);
    logic inst_valid [FRONTEND_WIDTH];
    logic [31:0] inst [FRONTEND_WIDTH];
    logic [31:0] b_imm [FRONTEND_WIDTH];
    logic [31:0] pc [FRONTEND_WIDTH];
    logic [31:0] pc_p_imm[FRONTEND_WIDTH];
    logic is_br [FRONTEND_WIDTH];
    logic is_jalr[FRONTEND_WIDTH];                  

    assign if1_if2_bp = (br_mask_bp | iq_bp) & inst_valid[0];

    logic rd_is_link, rs1_is_link, rd_eq_rs1;
    logic jal_is_link;
    logic jalr_can_predict;

    // Signals from Fetch1 (Branches, JALR, and JAL)
    logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_br;
    logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jalr; //Invalidate everything post jalr
    logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jal;  
    logic br_exists;
    logic jalr_exists;
    logic jal_exists;

    typedef enum logic [1:0] {
        j_none,                 
        j_br,
        j_jal,             
        j_jalr                 
    } j_type_t;
    
    j_type_t j_type;

    always_comb begin
        //if rd != rs, then POP and PUSH, else just PUSH
        rd_is_link  = (inst[earliest_jalr][11:7]  == 5'd1) | (inst[earliest_jalr][11:7]  == 5'd5);  //if rd is 1 or 5, then PUSH
        rs1_is_link = (inst[earliest_jalr][19:15] == 5'd1) | (inst[earliest_jalr][19:15] == 5'd5); //if rs1 is 1 or 5, then POP
        rd_eq_rs1 = (inst[earliest_jalr][11:7] == inst[earliest_jalr][19:15]); //They're equal then we only push

        //We pop if rs1 is link and rd is not rs1
        //We use auipc value if rd = rs1 and they are both linked
        jalr_can_predict = (rs1_is_link & !rd_eq_rs1 & !ras_empty) | (rd_is_link & rs1_is_link & rd_eq_rs1);

        jal_is_link = (inst[earliest_jal][11:7]  == 5'd1) | (inst[earliest_jal][11:7]  == 5'd5);
    end

    logic br_pred;
    assign br_pred = pht_counter[1];

    //Jalr destination prediction variables
    logic [31:0] jalr_dst;

    logic is_auipc [FRONTEND_WIDTH];
    logic [4:0] auipc_rd_addr [FRONTEND_WIDTH];
    logic [$clog2(FRONTEND_WIDTH)-1:0] last_valid_auipc; 
    logic auipc_exists;
    logic last_is_auipc_latch;
    logic cur_is_auipc;
    logic [31:0] prev_auipc_result;
    logic [4:0] prev_auipc_dst;
    logic [31:0] auipc_result;
    logic [4:0] auipc_check_addr;

    always_ff @ (posedge clk) begin
        if (rst | flush) begin
            prev_auipc_dst <= '0;
            prev_auipc_result <= '0; 
            last_is_auipc_latch <= '0;
        end else if (!if1_if2_bp) begin
            if (auipc_exists) begin
                prev_auipc_result <= pc_p_imm[last_valid_auipc];
                prev_auipc_dst <= auipc_rd_addr[last_valid_auipc];
            end
            if (inst_valid[0]) last_is_auipc_latch <= auipc_exists;
        end
    end

    logic jalr_from_auipc;
    always_comb begin
        // Saving AUIPC Result in Case JALR in instruction for the next cycle
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            is_auipc[i] = (inst[i][6:0] == op_b_auipc);
            auipc_rd_addr[i] = inst[i][11:7]; 
        end
        
        last_valid_auipc = '0;
        auipc_exists = '0;
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            if (is_auipc[i] & inst_valid[i]) begin
                last_valid_auipc = ($clog2(FRONTEND_WIDTH))'(i);
                auipc_exists = '1;
            end
        end

        cur_is_auipc = (earliest_jalr == '0) ? '0 : (is_auipc[earliest_jalr-1]); // Check is JALR & AUIPC is in same Cycle & whether AUIPC is the previous instruction

        if(cur_is_auipc) begin // Last slot of Previous Cycle is not AUIPC & JALR+AUIPC combo in the current cycle
            auipc_result = pc_p_imm[earliest_jalr-1];
            auipc_check_addr = auipc_rd_addr[earliest_jalr-1];
        end else if(last_is_auipc_latch & (j_type == j_jalr)) begin // Prioritize the prevous one over current one
            auipc_result = prev_auipc_result;
            auipc_check_addr = prev_auipc_dst;
        end else begin
            auipc_result = pc_p_imm[last_valid_auipc];
            auipc_check_addr = '0;
        end

        jalr_dst = (rs1_is_link & !rd_eq_rs1 & !ras_empty) ? ras_dst : (auipc_result + b_imm[earliest_jalr]);
        jalr_from_auipc = rs1_is_link & rd_is_link & rd_eq_rs1 & (inst[earliest_jalr][19:15] == auipc_check_addr);
    end

    always_comb begin
        // Choose the Earliest Taken Jump, anything after becomes invalid
        earliest_jump = '0;
        j_type = j_none;
        if2_jump = '0;

        if (br_exists & br_pred & inst_valid[earliest_br]) begin
            earliest_jump = earliest_br;
            if2_jump = '1;
            j_type = j_br;
        end
        
        if (jalr_exists & jalr_can_predict & inst_valid[earliest_jalr]) begin 
            if (!if2_jump) begin
                earliest_jump = earliest_jalr;
                j_type = j_jalr;
            end else begin
                j_type = earliest_jalr < earliest_jump ? j_jalr : j_type;
                earliest_jump = earliest_jalr < earliest_jump ? earliest_jalr : earliest_jump;
            end
            if2_jump = '1;
        end
        
        // if (jal_exists) begin
        //     if (!if2_jump) begin
        //         earliest_jump = earliest_jal;
        //         j_type = j_jal;
        //     end else begin
        //         j_type = earliest_jal < earliest_jump ? j_jal : j_type;
        //         earliest_jump = earliest_jal < earliest_jump ? earliest_jal : earliest_jump;
        //     end
        //     if2_jump = '1;
        // end
    end

    //If we can't predict a jalr, we need to invalidate every instruction until a flush comes in
    logic wait_jalr_flush;
    always_ff @(posedge clk) begin
        if (rst | flush) begin
            wait_jalr_flush <= '0;
        end else if (!if1_if2_bp) begin
            wait_jalr_flush <= (j_type == j_jalr) & (if2_id_stage_reg_n[earliest_jalr].prediction == '0);
        end
    end

    always_comb begin
        // Branch Mask Req, depends on earliest jump
        for(integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            br_mask_req[i] = '0;
            if (is_br[i]) begin
                br_mask_req[i] = inst_valid[i] & (!if2_jump || ($clog2(FRONTEND_WIDTH)'(i) <= earliest_jump)) & !flush;     //Anything after earliest jump is invalid, but jalr could always mispredict target
            end else if (is_jalr[i]) begin
                br_mask_req[i] = inst_valid[i] & (!if2_jump || ($clog2(FRONTEND_WIDTH)'(i) <= earliest_jump)) & !((j_type == j_jalr) & jalr_from_auipc) & !flush; 
            end
        end

        //IF2 jump destination prediction depends if the earliest jump is a jalr or not
        fetch_dst = (j_type == j_jalr) ? jalr_dst : pc_p_imm[earliest_jump];
        fetch_dst[1:0] = '0;
        fetch_ord = if1_if2_stage_reg[earliest_jump].order;
        
        // JAL: push if rd is link
        // JALR table:
        //   rd link, rs1 not link         → push
        //   rd not link, rs1 link         → pop
        //   both link, rd != rs1          → pop + push
        //   both link, rd == rs1          → push
        ras_pop  = '0;
        ras_push = '0;

        if (if2_jump & !flush) begin
            case (j_type)
                j_jalr: begin
                    ras_push = rd_is_link;
                    ras_pop  = rs1_is_link & (!rd_is_link || !rd_eq_rs1) & if2_jump & !ras_empty;
                end
                default: ;
            endcase
        end

        ras_pcp4 = if1_if2_stage_reg[earliest_jump].pc_next;

        if (jal_exists & jal_is_link & !flush & inst_valid[earliest_jal]) begin
            ras_push = '1;
            ras_pcp4 = if1_if2_stage_reg[earliest_jal].pc_next;
        end
    end

    //Stage Register Assign
    always_comb begin
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            // Pass through from IF1
            if2_id_stage_reg_n[i].pc        = if1_if2_stage_reg[i].pc;          
            if2_id_stage_reg_n[i].pc_next   = if1_if2_stage_reg[i].pc_next;     //PC next will stay as PCP4, just because we will recompute it anyway in FU_BR
            if2_id_stage_reg_n[i].inst      = if1_if2_stage_reg[i].inst;
            if2_id_stage_reg_n[i].order     = if1_if2_stage_reg[i].order;
            
            // Squash instructions after the earliest jump
            if2_id_stage_reg_n[i].inst_valid = ((if2_jump && ($clog2(FRONTEND_WIDTH))'(i) > earliest_jump) | wait_jalr_flush) ? '0 : if1_if2_stage_reg[i].inst_valid;
            iq_queue[i] = if2_id_stage_reg_n[i].inst_valid;

            // Branch fields computed in IF2
            if2_id_stage_reg_n[i].prediction        = if2_jump & (($clog2(FRONTEND_WIDTH)'(i)) == earliest_jump); 
            if2_id_stage_reg_n[i].prediction_target = fetch_dst;                        //For JALR Specifically, this is used to check if the prediction target was correct
            if2_id_stage_reg_n[i].br_mask           = br_mask[i];                       //Every instruction has a branch mask for flushing
            if2_id_stage_reg_n[i].mask_addr         = mask_addr[i];                     //Use for easy branch flush check (for branches specifically)
            if2_id_stage_reg_n[i].checkpoint        = br_mask_req[i];
            if2_id_stage_reg_n[i].pht_counter       = pht_counter;
            if2_id_stage_reg_n[i].pht_index         = pht_index;
        end
    end
    
    //Aliases
    always_comb begin
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            inst_valid[i] = if1_if2_stage_reg[i].inst_valid;
            inst[i] = if1_if2_stage_reg[i].inst;
            pc[i] = if1_if2_stage_reg[i].pc;
            b_imm[i] = {{20{inst[i][31]}}, inst[i][31:20]};
            pc_p_imm[i] = if1_if2_stage_reg[i].pc_p_imm;
            is_br[i] = if1_if2_stage_reg[i].is_br;
            is_jalr[i] = if1_if2_stage_reg[i].is_jalr;
        end

        earliest_br   = if1_if2_pack_reg.earliest_br;
        earliest_jalr = if1_if2_pack_reg.earliest_jalr;
        earliest_jal  = if1_if2_pack_reg.earliest_jal;
        br_exists     = if1_if2_pack_reg.br_exists;
        jalr_exists   = if1_if2_pack_reg.jalr_exists;
        jal_exists    = if1_if2_pack_reg.jal_exists;
    end

endmodule
