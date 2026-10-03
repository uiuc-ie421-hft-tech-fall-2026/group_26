// One-frame AXI-Stream packet window. pkt_rdata[7:0] is the byte at pkt_addr.
module pkt_axis_feeder #(
    parameter int MAX_LEN = 256
) (
    input  logic        clk,
    input  logic        rst,

    input  logic [7:0]  s_axis_tdata,
    input  logic        s_axis_tvalid,
    input  logic        s_axis_tlast,
    output logic        s_axis_tready,

    input  logic [15:0] pkt_addr,
    output logic [31:0] pkt_rdata,
    output logic        pkt_valid,
    output logic [15:0] pkt_len,
    input  logic        pkt_pop,

    input  logic [15:0] dbg_addr,
    output logic [7:0]  dbg_byte
);

    logic [7:0]  mem [MAX_LEN];
    logic [15:0] wr_ptr;
    logic        frame_valid;
    logic [15:0] frame_len;

    assign s_axis_tready = !frame_valid;
    assign pkt_valid = frame_valid;
    assign pkt_len = frame_len;

    always_ff @(posedge clk) begin
        if (rst) begin
            wr_ptr <= '0;
            frame_valid <= 1'b0;
            frame_len <= '0;
        end else if (pkt_pop && frame_valid) begin
            frame_valid <= 1'b0;
            wr_ptr <= '0;
            frame_len <= '0;
        end else if (s_axis_tvalid && s_axis_tready) begin
            mem[wr_ptr] <= s_axis_tdata;
            if (s_axis_tlast) begin
                frame_valid <= 1'b1;
                frame_len <= wr_ptr + 16'd1;
                wr_ptr <= '0;
            end else begin
                wr_ptr <= wr_ptr + 16'd1;
            end
        end
    end

    function automatic logic [7:0] byte_at(input logic [15:0] addr);
        if (frame_valid && addr < frame_len && addr < MAX_LEN[15:0])
            return mem[addr];
        return 8'h00;
    endfunction

    always_comb begin
        pkt_rdata = {
            byte_at(pkt_addr + 16'd3),
            byte_at(pkt_addr + 16'd2),
            byte_at(pkt_addr + 16'd1),
            byte_at(pkt_addr)
        };
        dbg_byte = (dbg_addr < MAX_LEN[15:0]) ? mem[dbg_addr] : 8'h00;
    end

endmodule
