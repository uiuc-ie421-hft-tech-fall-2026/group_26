module dp_ff_array #(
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
    output logic [WIDTH-1:0]     dout0,

    // PORT 1
    input  logic                 csb1,
    input  logic                 web1,
    input  logic [S_INDEX-1:0]   addr1,
    input  logic [WIDTH-1:0]     din1,
    output logic [WIDTH-1:0]     dout1
);

    localparam NUM_SETS = 2**S_INDEX;

    logic [WIDTH-1:0] internal_array [NUM_SETS];


    //----------------------------------------
    // Registered inputs
    //----------------------------------------
    logic                 csb0_r, web0_r;
    logic [S_INDEX-1:0]   addr0_r;
    logic [WIDTH-1:0]     din0_r;

    logic                 csb1_r, web1_r;
    logic [S_INDEX-1:0]   addr1_r;
    logic [WIDTH-1:0]     din1_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            web0_r  <= 1'b1;
            addr0_r <= 'x;
            din0_r  <= 'x;

            web1_r  <= 1'b1;
            addr1_r <= 'x;
            din1_r  <= 'x;
        end else begin
            if (!csb0) begin
                web0_r  <= web0;
                addr0_r <= addr0;
                din0_r  <= din0;
            end

            if (!csb1) begin
                web1_r  <= web1;
                addr1_r <= addr1;
                din1_r  <= din1;
            end
        end
    end

    //----------------------------------------
    // Write ports
    //----------------------------------------
    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < NUM_SETS; i++) begin
                internal_array[i] <= '0;
            end
        end else begin
            if (!csb0 && !web0)
                internal_array[addr0] <= din0;

            if (!csb1 && !web1)
                internal_array[addr1] <= din1;
        end
    end

    //----------------------------------------
    // asynchronous reads
    //----------------------------------------
    always_comb begin
        dout0 = internal_array[addr0_r];
        dout1 = internal_array[addr1_r];
    end

endmodule
