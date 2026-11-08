module mul_pipe #(
    parameter A_WIDTH = 33,
    parameter B_WIDTH = 33,
    parameter STAGES  = 2
) (
    input  logic                         clk,
    input  logic signed [A_WIDTH-1:0]    a,
    input  logic signed [B_WIDTH-1:0]    b,
    output logic signed [A_WIDTH+B_WIDTH-1:0] out
);
    localparam P_WIDTH = A_WIDTH + B_WIDTH;
    logic signed [P_WIDTH-1:0] pipe [STAGES-1];

    
    always_ff @(posedge clk) begin
        pipe[0] <= P_WIDTH'(a * b);
        for (integer unsigned i = 1; i < $unsigned(STAGES-1); i++) begin
            pipe[i] <= pipe[i-1];
        end
    end

    assign out = pipe[STAGES-2];

endmodule
