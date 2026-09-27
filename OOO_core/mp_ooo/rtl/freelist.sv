//Note, only works with prf 64 for now 

module freelist 
import params::*;
#(
    parameter DATA_WIDTH = PRF_DEPTH_LOG2
)(
    input logic clk, 
    input logic rst,
    
    input  logic [DATA_WIDTH-1:0] data_in [COMMIT_WIDTH],
    input  logic queue [COMMIT_WIDTH],  
    input  logic [BACKEND_WIDTH-1:0] deque,  
    output logic [DATA_WIDTH-1:0] data_out [BACKEND_WIDTH],
    output logic empty,

    //Backpressure
    input logic rn_dp_bp,

    //Flush logic
    input logic flush, 
    input logic [$clog2(BR_MASK_LEN):0] flush_addr,

    //Checkpoint logic
    input logic checkpoint[BACKEND_WIDTH],
    input logic [$clog2(BR_MASK_LEN):0] checkpoint_addr[BACKEND_WIDTH]
);

    localparam SIZE = FL_SIZE;
    // localparam FL_DEPTH_LOG2 = $clog2(SIZE);
    localparam BACKEND_WIDTH_LOG2 = $clog2(BACKEND_WIDTH);

    logic [FL_DEPTH_LOG2:0] head;
    logic [FL_DEPTH_LOG2:0] tail, tail_next;
    logic [FL_DEPTH_LOG2:0] count;
    logic [DATA_WIDTH-1:0] FIFO [SIZE];

    logic [FL_DEPTH_LOG2:0] tail_checkpoint [BR_MASK_LEN];
    logic [FL_DEPTH_LOG2:0] tail_checkpoint_next [BR_MASK_LEN];

    logic [$clog2(COMMIT_WIDTH+1)-1:0] queue_count;

    assign count      = (head - tail);        
    assign empty      = count < (FL_DEPTH_LOG2+1)'(BACKEND_WIDTH);              //Stall if we can't issue at least 2 (cuz of comb loop)

    logic [$clog2(BACKEND_WIDTH):0] alloc_offset;
    logic [$clog2(COMMIT_WIDTH):0] queue_offset;
    logic [$clog2(COMMIT_WIDTH):0] head_offset[COMMIT_WIDTH];
    

    always_ff @(posedge clk) begin
        if (rst) begin 
            //32 Registers are always occupied
            tail <= '0;
            head <= $unsigned((FL_DEPTH_LOG2+1)'(SIZE));

            for (integer unsigned i = 0; i < SIZE; i++) begin
                FIFO[i] <= DATA_WIDTH'(i + 32);
            end
        end else begin
            // only actually write to FIFO if not being read out this cycle
            // i.e. suppress enqueue if bypassing 
            for (integer unsigned s = 0; s < COMMIT_WIDTH; s++) begin
                if (queue[s]) begin
                    FIFO[(FL_DEPTH_LOG2)'(head+head_offset[s])] <= data_in[s];
                end
            end
            head <= head + queue_count;
            
            if ((!rn_dp_bp & !empty) | flush) begin
                tail <= tail_next;
            end
            if (!rn_dp_bp & !empty) begin
                for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
                    tail_checkpoint[i] <= tail_checkpoint_next[i];
                end
            end
        end
    end

    always_comb begin
        //To support partial commits
        queue_count = '0;
        for (integer unsigned i = 0; i < COMMIT_WIDTH; i++) begin
            queue_count = queue_count + queue[i];
        end
        
        //In case of this pattern in superscalar : 01, where rd[0] = 0, and rd[1] is nonzero
        //We DONT want 0 to write to FIFO[head], but have rd[1] write there instead
        //rd == 0   -> queue_offset doesnt increment, so the next data will overwrite that slot
        //rd != 0   -> queue_offset increments, so the next data won't overwrite
        queue_offset = '0;
        for (integer unsigned s = 0; s < COMMIT_WIDTH; s++) begin
            head_offset[s] = queue_offset;
            if (queue[s]) begin
                queue_offset = queue_offset + 1'b1;
            end
        end


        //Make sure we send out the correct free register
        //In case of this pattern in superscalar
        //rd == 0   -> don't issue tail   
        //rd != 0   -> issue tail instead of tail + 1
        alloc_offset = '0;
        for (integer unsigned s = 0; s < BACKEND_WIDTH; s++) begin
            data_out[s]   = FIFO[(FL_DEPTH_LOG2)'(tail + alloc_offset)];
            if (!empty & deque[s]) begin   
                alloc_offset = alloc_offset + 1'b1;
            end
        end

        /*
            Superscalar checkpointing
            br, add
            checkpoint after issuing br
        */
        tail_next = tail;
        for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
            tail_checkpoint_next[i] = tail_checkpoint[i];
        end
        
        for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
            if (deque[i]) 
                tail_next = tail_next + 1'b1;
                
            if (checkpoint[i]) 
                tail_checkpoint_next[checkpoint_addr[i][$clog2(BR_MASK_LEN)-1:0]] = tail_next;
        end
        
        //Flush takes priority
        if (flush) begin
            tail_next = tail_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]];
        end

    end
endmodule
