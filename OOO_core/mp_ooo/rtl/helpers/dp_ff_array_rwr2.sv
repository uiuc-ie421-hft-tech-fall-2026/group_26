module dp_ff_array_rwr2 #(
    parameter S_INDEX = 4,
    parameter WIDTH   = 1
)(
    input  logic                 clk,
    input  logic                 rst,

    // PORT 0 - READ/WRITE
    input  logic                 csb0,
    input  logic                 web0,
    input  logic [S_INDEX-1:0]   addr0,
    input  logic [WIDTH-1:0]     din0,
    output logic [WIDTH-1:0]     dout0,

    // PORT 1 - READ ONLY
    input  logic                 csb1,
    input  logic [S_INDEX-1:0]   addr1,
    output logic [WIDTH-1:0]     dout1,

    // PORT 2 - WRITE ONLY
    input  logic                 web2,
    input  logic [S_INDEX-1:0]   addr2,
    input  logic [WIDTH-1:0]     din2
);

    localparam NUM_SETS = 2**S_INDEX;

    logic [WIDTH-1:0] internal_array [NUM_SETS];

    logic [S_INDEX-1:0]   addr0_r;
    logic [WIDTH-1:0]     din0_r;

    logic [S_INDEX-1:0]   addr1_r;

    always_ff @(posedge clk) begin
        if (rst) begin
            addr0_r <= '0;
            addr1_r <= '0;
        end else begin
            if (!csb0) begin
                addr0_r <= addr0;
            end
            if (!csb1) begin
                addr1_r <= addr1;
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            for (integer i = 0; i < NUM_SETS; i++)
                internal_array[i] <= '0;
        end else begin
            if (!web0)
                internal_array[addr0] <= din0;
            if (!web2)
                internal_array[addr2] <= din2;
        end
    end

    always_comb begin
        dout0 = internal_array[addr0_r];
        dout1 = internal_array[addr1_r];
    end

endmodule
