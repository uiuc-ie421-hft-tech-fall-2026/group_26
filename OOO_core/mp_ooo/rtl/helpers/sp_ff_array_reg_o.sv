module sp_ff_array_reg_o #(
    parameter S_INDEX = 4,
    parameter WIDTH   = 1
)(
    input  logic                 clk,
    input  logic                 rst,
    // PORT 0
    input  logic                 csb0,
    input  logic                 web0,
    input  logic [S_INDEX-1:0]   addr0,
    input  logic [WIDTH-1:0]     din0,
    output logic [WIDTH-1:0]     dout0
);

    localparam NUM_SETS = 2**S_INDEX;

    logic [WIDTH-1:0] internal_array [NUM_SETS];

    //----------------------------------------
    // Registered inputs (write path only)
    //----------------------------------------
    logic                 web0_r;
    logic [S_INDEX-1:0]   addr0_r;
    logic [WIDTH-1:0]     din0_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            web0_r  <= 1'b1;
            addr0_r <= '0;
            din0_r  <= '0;
        end else if (!csb0) begin
            web0_r  <= web0;
            addr0_r <= addr0;
            din0_r  <= din0;
        end
    end

    //----------------------------------------
    // Write port (2-cycle latency, unchanged)
    //----------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < NUM_SETS; i++) begin
                internal_array[i] <= '0;
            end
        end else begin
            if (!web0_r)
                internal_array[addr0_r] <= din0_r;
        end
    end

    //----------------------------------------
    // Registered read output (1-cycle latency)
    //----------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            dout0 <= '0;
        end else begin
            if (!csb0 && web0)
                dout0 <= internal_array[addr0];
        end
    end

endmodule
