module ras
import params::*;
import rv32im_types::*;
#(

)(
    input  logic        clk,
    input  logic        rst,

    // To Fetch2
    output logic [31:0] ras_dst,
    output logic        empty,

    // From Fetch2
    input  logic        ras_pop,
    input  logic        ras_push,
    input  logic [31:0] ras_push_data,
    input  logic [$clog2(FRONTEND_WIDTH)-1:0] earliest_jump,
    input  logic [FRONTEND_WIDTH-1:0]       checkpoint,
    input  logic [$clog2(BR_MASK_LEN):0] checkpoint_addr [FRONTEND_WIDTH],
    input  logic        if1_if2_bp,

    //From CDB
    input  logic        flush,
    input  logic [$clog2(BR_MASK_LEN):0] flush_addr
);

    //TODO: Add a checkpoint for top to prevent RAS corruption
    //OR: if we can't resolve a jalr, bubble every instruction that comes in, until the JALR resolves from FU
    
    localparam SIZE = 1 << RAS_DEPTH_LOG2;

    logic [31:0]             stack [SIZE];
    logic [31:0]             stack_next [SIZE];
    logic [RAS_DEPTH_LOG2+RAS_OVERFLOW_LOG2:0] top;
    logic [RAS_DEPTH_LOG2+RAS_OVERFLOW_LOG2:0] top_next;

    logic [31:0]             tos_checkpoint [BR_MASK_LEN];
    logic [31:0]             tos_checkpoint_next [BR_MASK_LEN];
    logic [RAS_DEPTH_LOG2+RAS_OVERFLOW_LOG2:0] top_checkpoint [BR_MASK_LEN];
    logic [RAS_DEPTH_LOG2+RAS_OVERFLOW_LOG2:0] top_checkpoint_next [BR_MASK_LEN];

    assign empty   = (top == '0);
    assign ras_dst = empty ? '0 : stack[top[RAS_DEPTH_LOG2-1:0] - 1'b1];

    always_ff @(posedge clk) begin
        if (rst) begin
            top <= '0;
            for (integer unsigned i = 0; i < SIZE; i++) begin
                stack[i] <= '0;
            end

            for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
                top_checkpoint[i] <= '0;
                tos_checkpoint[i] <= '0;
            end
        end else begin
            top <= top_next;
            
            for (integer unsigned i = 0; i < SIZE; i++) begin
                stack[i] <= stack_next[i];
            end

            for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
                top_checkpoint[i] <= top_checkpoint_next[i];
                tos_checkpoint[i] <= tos_checkpoint_next[i];
            end
        end
    end

    always_comb begin
        top_next = top;
        stack_next = stack;

        for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
            top_checkpoint_next[i] = top_checkpoint[i];
            tos_checkpoint_next[i] = tos_checkpoint[i];
        end

        if (!if1_if2_bp) begin
            if (ras_push & ras_pop) begin
                // Pop, then push: TOS used as target, overwrite with new return addr
                stack_next[top[RAS_DEPTH_LOG2-1:0] - 1'b1] = ras_push_data;
                // Top unchanged
            end else if (ras_push) begin
                stack_next[top[RAS_DEPTH_LOG2-1:0]] = ras_push_data;
                top_next = top + 1'b1;
            end else if (ras_pop) begin
                top_next = top - 1'b1;
            end
        end

        for (integer unsigned s = 0; s < FRONTEND_WIDTH; s++) begin
            if (checkpoint[s] & !if1_if2_bp) begin
                if (($clog2(FRONTEND_WIDTH))'(s) < earliest_jump) begin
                    top_checkpoint_next[checkpoint_addr[s][$clog2(BR_MASK_LEN)-1:0]] = top;
                    tos_checkpoint_next[checkpoint_addr[s][$clog2(BR_MASK_LEN)-1:0]] = stack[top[RAS_DEPTH_LOG2-1:0] - 1'b1];
                end else begin
                    top_checkpoint_next[checkpoint_addr[s][$clog2(BR_MASK_LEN)-1:0]] = top_next;
                    tos_checkpoint_next[checkpoint_addr[s][$clog2(BR_MASK_LEN)-1:0]] = stack_next[top_next[RAS_DEPTH_LOG2-1:0] - 1'b1];
                end
            end
        end

        //Flush always gets prioritized
        if (flush) begin
            top_next = top_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]];
            stack_next[top_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]][RAS_DEPTH_LOG2-1:0] - 1'b1] = tos_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]];
        end
    end

endmodule

