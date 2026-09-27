module gshare_fifo
import params::*;
#(
    parameter DEPTH_LOG2 = 4,
    parameter DATA_WIDTH = PHT_DEPTH_LOG2 + 2,
    parameter DEQ_WIDTH = 2
)(
    input  logic clk,
    input  logic rst,
    input  logic [DATA_WIDTH-1:0] data_in [COMMIT_WIDTH],
    input  logic                  enq [COMMIT_WIDTH],
    input  logic                  deq [DEQ_WIDTH],
    output logic [DATA_WIDTH-1:0] data_out [DEQ_WIDTH],
    output logic                  empty [DEQ_WIDTH]
);

    localparam SIZE = (1 << DEPTH_LOG2);

    logic [DEPTH_LOG2:0] head, tail;
    logic [DEPTH_LOG2:0] count;
    logic [DATA_WIDTH-1:0] fifo [SIZE];

    logic [$clog2(COMMIT_WIDTH+1)-1:0] enq_count;
    logic [$clog2(COMMIT_WIDTH):0]     offset_tmp;
    logic [$clog2(COMMIT_WIDTH):0]     head_offset [COMMIT_WIDTH];
    logic [$clog2(DEQ_WIDTH+1)-1:0]    deq_count;

    assign count = head - tail;

    assign empty[0] = (count == '0);
    assign empty[1] = deq[0] ? (count <= (DEPTH_LOG2+1)'(1)) : (count == '0);

    assign data_out[0] = fifo[(DEPTH_LOG2)'(tail)];
    assign data_out[1] = deq[0] ? fifo[(DEPTH_LOG2)'(tail + 1'b1)] : fifo[(DEPTH_LOG2)'(tail)];

    always_comb begin
        enq_count = '0;
        for (integer unsigned i = 0; i < COMMIT_WIDTH; i++) begin
            enq_count = enq_count + enq[i];
        end

        offset_tmp = '0;
        for (integer unsigned s = 0; s < COMMIT_WIDTH; s++) begin
            head_offset[s] = offset_tmp;
            if (enq[s]) begin
                offset_tmp = offset_tmp + 1'b1;
            end
        end

        deq_count = '0;
        for (integer unsigned i = 0; i < DEQ_WIDTH; i++) begin
            deq_count = deq_count + (deq[i] && !empty[i]);
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            head <= '0;
            tail <= '0;
        end else begin
            for (integer unsigned s = 0; s < COMMIT_WIDTH; s++) begin
                if (enq[s]) begin
                    fifo[(DEPTH_LOG2)'(head + head_offset[s])] <= data_in[s];
                end
            end
            head <= head + enq_count;
            tail <= tail + deq_count;
        end
    end

endmodule