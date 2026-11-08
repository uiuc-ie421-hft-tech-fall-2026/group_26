// Behavioral model of OpenRAM mp_cache_data_array (sim only).
// 256-bit words, 16 entries, byte write mask (32 bits), active-low csb/web.
module mp_cache_data_array (
    input  logic         clk0,
    input  logic         csb0,
    input  logic         web0,
    input  logic [3:0]   addr0,
    input  logic [31:0]  wmask0,
    input  logic [255:0] din0,
    output logic [255:0] dout0
);
    logic [255:0] mem [16];
    logic [3:0]   addr_q;
    logic         web_q;
    logic [31:0]  wmask_q;
    logic [255:0] din_q;
    logic         active_q;

    initial begin
        for (int i = 0; i < 16; i++) mem[i] = '0;
    end

    always_ff @(posedge clk0) begin
        active_q <= ~csb0;
        if (~csb0) begin
            addr_q  <= addr0;
            web_q   <= web0;
            wmask_q <= wmask0;
            din_q   <= din0;
        end else begin
            web_q <= 1'b1;
        end
        if (active_q && ~web_q) begin
            for (int b = 0; b < 32; b++) begin
                if (wmask_q[b])
                    mem[addr_q][b*8 +: 8] <= din_q[b*8 +: 8];
            end
        end
    end

    assign dout0 = mem[addr_q];
endmodule
