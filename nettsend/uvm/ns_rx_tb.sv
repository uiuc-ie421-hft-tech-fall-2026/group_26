`timescale 1ns/1ps
module ns_rx_tb;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import ns_rx_uvm_pkg::*;

    logic clk = 0;
    always #5 clk = ~clk;
    ns_rx_if vif(clk);

    always_ff @(posedge clk)
        vif.timestamp <= vif.rst ? 64'h1000 : vif.timestamp + 64'd1;

    rx_feed #(.DATA_BYTES(16), .SYMBOL_COUNT(4)) dut (
        .clk(clk), .rst(vif.rst), .timestamp(vif.timestamp),
        .s_valid(vif.s_valid), .s_ready(vif.s_ready), .s_data(vif.s_data), .s_keep(vif.s_keep),
        .s_sop(vif.s_sop), .s_eop(vif.s_eop), .s_mac_error(vif.s_mac_error), .s_status(vif.s_status),
        .cfg_valid(vif.cfg_valid), .cfg_ready(vif.cfg_ready), .cfg(vif.cfg), .cfg_symbols(vif.cfg_symbols),
        .arm(vif.arm), .disarm(vif.disarm), .ticket_id_exhausted(vif.ticket_id_exhausted),
        .configured(vif.configured), .armed(vif.armed), .session_closed(vif.session_closed),
        .rx_busy(vif.rx_busy), .tx_permitted(vif.tx_permitted), .epoch(vif.epoch), .feed_fault(vif.feed_fault),
        .expected_sequence(vif.expected_sequence), .capture_stats(vif.capture_stats), .feed_stats(vif.feed_stats),
        .pkt_context(vif.pkt_context), .pkt_req_valid(vif.pkt_req_valid), .pkt_req_ready(vif.pkt_req_ready),
        .pkt_req(vif.pkt_req), .pkt_rsp_valid(vif.pkt_rsp_valid), .pkt_rsp_ready(vif.pkt_rsp_ready),
        .pkt_rsp(vif.pkt_rsp), .pkt_release_valid(vif.pkt_release_valid),
        .pkt_release_ready(vif.pkt_release_ready), .release_stale(vif.release_stale),
        .pkt_release(vif.pkt_release), .occupancy(vif.occupancy)
    );

    initial begin
        string test_name;
        vif.rst = 1;
        vif.timestamp = 0;
        vif.cfg_valid = 0;
        vif.arm = 0; vif.disarm = 0; vif.ticket_id_exhausted = 0;
        vif.s_valid = 0; vif.s_data = 0; vif.s_keep = 0;
        vif.s_sop = 0; vif.s_eop = 0; vif.s_mac_error = 0; vif.s_status = 0;
        vif.pkt_req_valid = 0; vif.pkt_rsp_ready = 1;
        vif.pkt_release_valid = 0; vif.pkt_release = '0;
        uvm_config_db#(virtual ns_rx_if)::set(null, "uvm_test_top*", "vif", vif);
        test_name = "ns_rx_random_test";
        void'($value$plusargs("UVM_TESTNAME=%s", test_name));
        run_test(test_name);
    end
endmodule
