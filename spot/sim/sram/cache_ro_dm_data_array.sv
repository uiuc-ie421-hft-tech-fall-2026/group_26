// Behavioral model of OpenRAM cache_ro_dm_data_array (sim only).
// 256-bit words, 64 entries, 1 RW port, active-low csb/web.
// Synchronous: address/control registered; data valid next cycle.
module cache_ro_dm_data_array (
    input  logic         clk0,
    input  logic         csb0,
    input  logic         web0,
    input  logic [5:0]   addr0,
    input  logic [255:0] din0,
    output logic [255:0] dout0
);
    logic [255:0] mem [64];
    logic [5:0]   addr_q;
    logic         web_q;
    logic [255:0] din_q;
    logic         active_q;

    initial begin
        for (int i = 0; i < 64; i++) mem[i] = '0;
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

    always_comb begin
        dout0 = mem[addr_q];
    end
endmodule
