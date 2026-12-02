module br_mask
import params::*;
import rv32im_types::*;
#(
    
)(
    input logic clk,
    input logic rst,

    //From fetch 2
    input logic [FRONTEND_WIDTH-1:0] mask_req,

    //From RS_BR resolution on mispredict
    input logic mask_flush,
    input logic [$clog2(BR_MASK_LEN):0] mask_fl_addr,
    input logic [BR_MASK_LEN-1:0] mask_replace,

    // From ROB: Comitting Branch Instruction
    input logic mask_commit [COMMIT_WIDTH],

    input logic if1_if2_bp,

    output logic full,
    output logic [$clog2(BR_MASK_LEN):0] mask_addr[FRONTEND_WIDTH], //For easy branch resolution

    // Output to Fetch2
    output logic [BR_MASK_LEN-1:0] mask [FRONTEND_WIDTH]
);

    logic [$clog2(BR_MASK_LEN):0] head, tail, count;
    logic [BR_MASK_LEN-1:0] mask_array, mask_array_next;
    logic [$clog2(FRONTEND_WIDTH):0] req_count;
    logic [$clog2(COMMIT_WIDTH):0] commit_count;
    logic [$clog2(FRONTEND_WIDTH):0] alloc_offset;
    
    always_comb begin
        req_count = '0;
        commit_count = '0;
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            req_count = req_count + mask_req[i];
        end
        for (integer unsigned i = 0; i < COMMIT_WIDTH; i++) begin
            commit_count = commit_count + mask_commit[i];
        end
    end

    assign count      = (head - tail);        
    assign full       = ($unsigned(($clog2(BR_MASK_LEN)+1)'(BR_MASK_LEN)) - count) < ($clog2(BR_MASK_LEN)+1)'(req_count);    

    logic mask_array_en;
    assign mask_array_en = mask_flush 
                        | (commit_count != '0) 
                        | (req_count != '0 & !if1_if2_bp);

    always_ff @(posedge clk) begin
        if(rst)begin
            head <= '0;
            tail <= '0;
            mask_array <= '0;
        end else begin
            if (mask_flush) begin
                head <= (mask_fl_addr + 1'b1);
            end else if (!if1_if2_bp && req_count != '0) begin // 
                head <= (head + req_count);
            end
            if(mask_array_en)begin // Mask Array Updates when we request, flushing, or committing
                mask_array <= mask_array_next;
            end 
            if (commit_count != '0)begin // Because we only need to update tail if we are commiting
                tail <= tail + commit_count;
            end
        end
    end
    
    always_comb begin
        // First, apply commits to get base mask
        mask_array_next = mask_array;

        // Now scan through the group
        alloc_offset = '0;

        if (mask_flush) begin
            mask_array_next = mask_array & mask_replace;
            mask_array_next[mask_fl_addr[$clog2(BR_MASK_LEN)-1:0]] = '1;
        end

        for (integer unsigned i = 0; i < COMMIT_WIDTH; i++) begin
            if (($clog2(COMMIT_WIDTH)+1)'(i) < commit_count) begin
                mask_array_next[($clog2(BR_MASK_LEN))'(tail[$clog2(BR_MASK_LEN)-1:0] + i)] = 1'b0;
            end
        end
        
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            // This instruction's mask is the current running mask
            mask_addr[i] = '0;
            mask[i] = mask_array_next;

            if (mask_req[i] & !if1_if2_bp) begin
                // This instruction is a branch, it claims a checkpoint slot
                mask_addr[i] = head + ($clog2(BR_MASK_LEN)+1)'(alloc_offset);

                // Also update mask_array_next so it reflects the new branch
                mask_array_next[($clog2(BR_MASK_LEN))'(head + alloc_offset)] = 1'b1;
                
                alloc_offset = alloc_offset + 1'b1;
            end
        end

        /*
            Theres an edgecase where a branch commits before a flush, so during the flush the commit tail is wrong

            Example sequence:
            XOOO -> 1st branch issue mask: OOOO
            XXOO -> 2nd branch issue mask: XOOO
            XXXO -> 3rd branch issue mask: XXOO
            OXXO -> 1st branch commits : OOOO

            If 2nd branch flush, the new branch mask should be OXOO instead of XXOO
            If 3rd branch flush, the new branch mask should be OXXO instead of XXXO
        */
    
    end
    
endmodule  


/*
    Example Edge Case

    Mask_array = 0011
    
    incoming: add, br
    correct_mask_out: 0000, 0000
    subsequent: 0100

    1 br incoming, pattern = 0 1
    2 br committing

    req_count = 1,
    commit_count = 2,

    mask_array_next = 1100
    run through first loop: 0000
    run through 2nd loop 1st pass: 0000 -> mask out 
    run through 2nd loop 2nd pass: 0000 -> mask out 
    any subsequent: 0100

*/
