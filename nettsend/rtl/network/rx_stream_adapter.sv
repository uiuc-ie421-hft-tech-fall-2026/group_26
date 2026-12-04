// The source presents FCS-free beats in wire order, starting at byte lane 0.
// This boundary consumes every valid beat outside of reset.
module rx_stream_adapter #(
    parameter int DATA_BYTES = 16
) (
    input logic rst,
    input logic s_valid,
    output logic s_ready,
    input logic [8*DATA_BYTES-1:0] s_data,
    input logic [DATA_BYTES-1:0] s_keep,
    input logic s_sop, s_eop, s_mac_error,
    input logic [31:0] s_status,

    output logic beat_valid,
    output logic [8*DATA_BYTES-1:0] beat_data,
    output logic [DATA_BYTES-1:0] beat_keep,
    output logic [15:0] beat_bytes,
    output logic beat_sop, beat_eop, beat_mac_error, beat_bad_keep,
    output logic [31:0] beat_status
);
    assign s_ready = !rst;
    assign beat_valid = s_valid && s_ready;
    assign beat_data = s_data;
    assign beat_keep = s_keep;
    assign beat_sop = s_sop;
    assign beat_eop = s_eop;
    assign beat_mac_error = s_mac_error;
    assign beat_status = s_status;
    assign beat_bytes = 16'($countones(s_keep));
    assign beat_bad_keep = s_keep == '0 || (s_keep & (s_keep + 1'b1)) != '0 ||
                           (!s_eop && !(&s_keep));

`ifndef SYNTHESIS
    initial assert (DATA_BYTES >= 4 && DATA_BYTES <= 64 && (DATA_BYTES & (DATA_BYTES - 1)) == 0)
        else $fatal(1, "invalid receive beat width");
`endif
endmodule
