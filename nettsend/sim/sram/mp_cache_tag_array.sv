// Behavioral model of OpenRAM mp_cache_tag_array (sim only).
// 24-bit words (23-bit tag + dirty), 16 entries, active-low csb/web.
module mp_cache_tag_array (
    input  logic        clk0,
    input  logic        csb0,
    input  logic        web0,
    input  logic [3:0]  addr0,
    input  logic [23:0] din0,
    output logic [23:0] dout0
);
    logic [23:0] mem [16];
    logic [3:0]  addr_q;
    logic        web_q;
    logic [23:0] din_q;
    logic        active_q;

    initial begin
        for (int i = 0; i < 16; i++) mem[i] = '0;
    end

    always_ff @(posedge clk0) begin
        active_q <= ~csb0;
        if (~csb0) begin
            addr_q <= addr0;
            web_q  <= web0;
            din_q  <= din0;
        end else begin
            web_q <= 1'b1;
        end
        if (active_q && ~web_q)
            mem[addr_q] <= din_q;
    end

    assign dout0 = mem[addr_q];
endmodule
