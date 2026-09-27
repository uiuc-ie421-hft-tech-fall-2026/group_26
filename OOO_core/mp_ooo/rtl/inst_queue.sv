module inst_queue
import params::*;
import rv32im_types::*;
#(
    parameter DEPTH_LOG2     = IQ_DEPTH_LOG2
)(
    input  logic clk,
    input  logic rst,

    input  if2_id_stage_reg_t         data_in  [FRONTEND_WIDTH],
    input  logic [FRONTEND_WIDTH-1:0] valid_in,
    input  logic                      deque,

    output if2_id_stage_reg_t data_out [BACKEND_WIDTH],

    input  logic [BR_MASK_LEN-1:0] mask_clear,

    input  logic br_mask_bp,

    output logic full,
    output logic empty
);

    localparam SIZE = 1 << DEPTH_LOG2;

    if2_id_stage_reg_t fifo [SIZE];
    logic [DEPTH_LOG2:0] head, tail, count;

    assign count = head - tail;
    assign empty = (count == '0);
    assign full  = count >= (DEPTH_LOG2+1'b1)'($unsigned(SIZE - FRONTEND_WIDTH));

    // --- Output: BACKEND_WIDTH entries, invalid if not enough ---
    always_comb begin
        for (integer unsigned i = 0; i < BACKEND_WIDTH; i++) begin
            data_out[i] = fifo[(DEPTH_LOG2)'(tail + i)];
            if (count > (DEPTH_LOG2+1)'(i)) begin
                data_out[i].inst_valid = '1;
            end else begin
                data_out[i].inst_valid = '0;
            end
            data_out[i].checkpoint = data_out[i].checkpoint & data_out[i].inst_valid;
            data_out[i].br_mask = data_out[i].br_mask & mask_clear;
        end
    end

    // --- Enqueue count ---
    logic [$clog2(FRONTEND_WIDTH):0] enq_count;

    always_comb begin
        enq_count = '0;
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            if (valid_in[i] & !br_mask_bp & !full) enq_count = enq_count + 1'b1;
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            head <= '0;
            tail <= '0;
            for (integer unsigned i = 0; i < SIZE; i++)
                fifo[i] <= '0;
        end else begin
            // Branch mask clear FIRST
            for (integer unsigned i = 0; i < SIZE; i++) begin
                fifo[i].br_mask <= fifo[i].br_mask & mask_clear;
            end

            // Enqueue SECOND — whole-struct write wins for enqueued slots
            for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
                if (valid_in[i] & !br_mask_bp & !full)
                    fifo[(DEPTH_LOG2)'(head + i)] <= data_in[i];
            end
            head <= head + (DEPTH_LOG2+1)'(enq_count);

            // Dequeue
            if (deque & !empty)
            tail <= tail + ((count >= (DEPTH_LOG2+1)'(BACKEND_WIDTH)) 
                            ? (DEPTH_LOG2+1)'(BACKEND_WIDTH) 
                            : count);
        end
    end

endmodule
