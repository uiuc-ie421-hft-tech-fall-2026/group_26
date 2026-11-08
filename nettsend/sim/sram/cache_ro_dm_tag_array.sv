// Behavioral model of OpenRAM cache_ro_dm_tag_array (sim only).
// 21-bit words, 64 entries, 1 RW + 1 RO port, active-low csb/web.
module cache_ro_dm_tag_array (
    input  logic        clk0,
    input  logic        csb0,
    input  logic        web0,
    input  logic [5:0]  addr0,
    input  logic [20:0] din0,
    output logic [20:0] dout0,

    input  logic        clk1,
    input  logic        csb1,
    input  logic [5:0]  addr1,
    output logic [20:0] dout1
);
    logic [20:0] mem [64];
    logic [5:0]  addr0_q, addr1_q;
    logic        web0_q;
    logic [20:0] din0_q;
    logic        active0_q;

    initial begin
        for (int i = 0; i < 64; i++) mem[i] = '0;
    end

    always_ff @(posedge clk0) begin
        active0_q <= ~csb0;
        if (~csb0) begin
            addr0_q <= addr0;
            web0_q  <= web0;
            din0_q  <= din0;
        end else begin
            web0_q <= 1'b1;
        end
        if (active0_q && ~web0_q)
            mem[addr0_q] <= din0_q;
    end

    always_ff @(posedge clk1) begin
        if (~csb1)
            addr1_q <= addr1;
    end

    assign dout0 = mem[addr0_q];
    assign dout1 = mem[addr1_q];
endmodule
