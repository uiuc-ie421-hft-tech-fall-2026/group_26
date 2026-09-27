module queue #(
    DEPTH_LOG2 = 4,
    DATA_WIDTH = 32
)(
    input logic clk, 
    input logic rst,
    
    input logic [DATA_WIDTH-1:0] data_in,
    input logic queue,
    input logic deque,
    output logic [DATA_WIDTH-1:0] data_out,
    output logic full,
    output logic empty
);

    localparam size = 1 << DEPTH_LOG2;

    logic [DEPTH_LOG2:0] head;
    logic [DEPTH_LOG2:0] tail;
    logic [DATA_WIDTH-1:0] FIFO [size];

    assign empty = (head == tail);
    assign full = (head[DEPTH_LOG2-1:0] == tail[DEPTH_LOG2-1:0] && head[DEPTH_LOG2] != tail[DEPTH_LOG2]);

    assign data_out = FIFO[tail[DEPTH_LOG2-1:0]];

    always_ff @(posedge clk) begin
        if (rst) begin
            head <= '0;
            tail <= '0;
            for (integer unsigned i = 0; i < size; i++) begin
                FIFO[i] <= '0;
            end
        end else begin
            // Doesn't support bypassing
            if (queue && !full) begin
                FIFO[head[DEPTH_LOG2-1:0]] <= data_in;
                head <= head + 1'b1;
            end
            
            if(deque && !empty)
            begin
                tail <= tail + 1'b1;
            end
        end
    end
    
    
endmodule
