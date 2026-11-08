//Queue with passthrough when empty
//From experiments we dont need this

module queue_bp #(
    DEPTH_LOG2 = 4,
    DATA_WIDTH = 32
)(
    input  logic                  clk,
    input  logic                  rst,
    input  logic [DATA_WIDTH-1:0] data_in,
    input  logic                  queue,
    input  logic                  deque,
    output logic [DATA_WIDTH-1:0] data_out,
    output logic                  full,
    output logic                  empty
);

    localparam size = 1 << DEPTH_LOG2;

    logic [DEPTH_LOG2:0]   head;
    logic [DEPTH_LOG2:0]   tail;
    logic [DATA_WIDTH-1:0] FIFO [size];

    logic bypass;

    assign empty   = (head == tail) & !queue;
    assign full    = (head[DEPTH_LOG2-1:0] == tail[DEPTH_LOG2-1:0]) && (head[DEPTH_LOG2] != tail[DEPTH_LOG2]);
    assign bypass  = (head == tail) & queue & deque;
    assign data_out = bypass ? data_in : FIFO[tail[DEPTH_LOG2-1:0]];

    always_ff @(posedge clk) begin
        if (rst) begin
            head <= '0;
            tail <= '0;
            for (integer unsigned i = 0; i < size; i++)
                FIFO[i] <= '0;
        end else begin
            if (queue && !full && !bypass) begin
                FIFO[head[DEPTH_LOG2-1:0]] <= data_in;
                head <= head + 1'b1;
            end
            if (deque && !empty && !bypass) begin
                tail <= tail + 1'b1;
            end
        end
    end

endmodule
