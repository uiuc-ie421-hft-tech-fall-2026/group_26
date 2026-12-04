// N-frame AXI-Stream packet window FIFO.
// pkt_rdata[7:0] is the byte at pkt_addr in the head frame.
// DEPTH=1 preserves single-frame behaviour for tb_top.
module pkt_axis_feeder #(
    parameter int MAX_LEN = 256,
    parameter int DEPTH   = 1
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
    localparam int IDX_W = (DEPTH <= 1) ? 1 : $clog2(DEPTH);

    logic [7:0]  mem [DEPTH][MAX_LEN];
    logic [15:0] len_q [DEPTH];
    logic        valid_q [DEPTH];

    logic [IDX_W-1:0] rd_idx, wr_idx;
    int               count;
    logic [15:0]      wr_ptr;
    logic             filling;

    logic do_pop, do_push;

    assign do_pop  = pkt_pop && valid_q[rd_idx];
    assign do_push = s_axis_tvalid && s_axis_tready && s_axis_tlast && wr_ptr < 16'(MAX_LEN);

    // Accept beats while not full, or while mid-fill of the current write slot.
    assign s_axis_tready = !rst && (filling || count < DEPTH);

    assign pkt_valid = valid_q[rd_idx];
    assign pkt_len   = len_q[rd_idx];

    always_ff @(posedge clk) begin
        if (rst) begin
            rd_idx  <= '0;
            wr_idx  <= '0;
            count   <= 0;
            wr_ptr  <= '0;
            filling <= 1'b0;
            for (int i = 0; i < DEPTH; i++) begin
                valid_q[i] <= 1'b0;
                len_q[i]   <= '0;
            end
        end else begin
            if (do_pop) begin
                valid_q[rd_idx] <= 1'b0;
                rd_idx <= (rd_idx == IDX_W'(DEPTH - 1)) ? '0 : (rd_idx + 1'b1);
            end

            if (s_axis_tvalid && s_axis_tready) begin
                if (wr_ptr < 16'(MAX_LEN))
                    mem[wr_idx][wr_ptr] <= s_axis_tdata;
                if (s_axis_tlast) begin
                    if (do_push) begin
                        len_q[wr_idx] <= wr_ptr + 16'd1;
                        valid_q[wr_idx] <= 1'b1;
                        wr_idx <= (wr_idx == IDX_W'(DEPTH - 1)) ? '0 : (wr_idx + 1'b1);
                    end
                    wr_ptr <= 0;
                    filling <= 0;
                end else begin
                    if (wr_ptr < 16'(MAX_LEN))
                        wr_ptr <= wr_ptr + 16'd1;
                    filling <= 1;
                end
            end

            unique case ({do_push, do_pop})
                2'b10: count <= count + 1;
                2'b01: count <= count - 1;
                default: ;
            endcase
        end
    end

    function automatic logic [7:0] byte_at(input logic [16:0] addr);
        if (valid_q[rd_idx] && addr < {1'b0, len_q[rd_idx]} && addr < 17'(MAX_LEN))
            return mem[rd_idx][addr];
        return 8'h00;
    endfunction

    always_comb begin
        pkt_rdata = {
            byte_at({1'b0, pkt_addr} + 17'd3),
            byte_at({1'b0, pkt_addr} + 17'd2),
            byte_at({1'b0, pkt_addr} + 17'd1),
            byte_at({1'b0, pkt_addr})
        };
        dbg_byte = (dbg_addr < MAX_LEN[15:0]) ? mem[rd_idx][dbg_addr] : 8'h00;
    end
endmodule
