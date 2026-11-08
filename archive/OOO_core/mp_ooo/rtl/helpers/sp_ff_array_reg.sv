module sp_ff_array_reg #(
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
    // Registered inputs
    //----------------------------------------
    logic                 web0_r;
    logic [S_INDEX-1:0]   addr0_r;
    logic [WIDTH-1:0]     din0_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            web0_r  <= 1'b1;
            addr0_r <= '0;
            din0_r  <= '0;
        end else begin
            if (!csb0) begin
                web0_r  <= web0;
                addr0_r <= addr0;
                din0_r  <= din0;
            end
        end
    end

    //----------------------------------------
    // Write port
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
    // Asynchronous read
    //----------------------------------------
    always_comb begin
        dout0 = internal_array[addr0_r];
    end

endmodule
