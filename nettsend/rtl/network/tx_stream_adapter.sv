// The sink advertises readiness before SOP. A private frame starts only with
// that credit, then remains on the stream through the accepted final beat.
module tx_stream_adapter #(
    parameter int FRAME_BYTES = 98,
    parameter int DATA_BYTES = 16
) (
    input logic clk, rst,
    input logic frame_candidate,
    input logic [8*FRAME_BYTES-1:0] frame_data,
    output logic frame_started, frame_completed,
    output logic m_valid,
    input logic m_ready,
    output logic [8*DATA_BYTES-1:0] m_data,
    output logic [DATA_BYTES-1:0] m_keep,
    output logic m_sop, m_eop
);
    localparam int OFFSET_BITS = $clog2(FRAME_BYTES + 1);
    logic [OFFSET_BITS-1:0] offset;
    logic streaming;

    assign frame_started = !rst && !streaming && frame_candidate && m_ready;
    assign m_valid = !rst && (streaming || frame_started);
    assign m_sop = frame_started;
    assign m_eop = m_valid && (int'(offset) + DATA_BYTES >= FRAME_BYTES);
    assign frame_completed = m_eop && m_ready;

    always_comb begin
        m_data = '0;
        m_keep = '0;
        for (int lane = 0; lane < DATA_BYTES; lane++) begin
            if (int'(offset) + lane < FRAME_BYTES) begin
                m_keep[lane] = 1;
                m_data[8*lane +: 8] = frame_data[8*(FRAME_BYTES - int'(offset) - lane) - 1 -: 8];
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            streaming <= 0;
            offset <= 0;
        end else if (m_valid && m_ready) begin
            streaming <= !m_eop;
            offset <= m_eop ? '0 : offset + OFFSET_BITS'(DATA_BYTES);
        end
    end

`ifndef SYNTHESIS
    initial assert (FRAME_BYTES >= 1 && DATA_BYTES >= 1) else $fatal(1, "invalid TX stream dimensions");
    assert property (@(posedge clk) disable iff (rst)
        m_valid && !m_ready |=> m_valid && $stable({m_data, m_keep, m_sop, m_eop}))
        else $fatal(1, "blocked transmit beat changed");
`endif
endmodule
