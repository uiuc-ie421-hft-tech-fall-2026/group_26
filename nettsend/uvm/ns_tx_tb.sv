module ns_tx_tb;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    import tx_pkg::*;
    import ns_tx_uvm_pkg::*;

    logic clk=0;
    always #5 clk=~clk;
    ns_tx_if vif(clk);
    always_ff @(posedge clk) vif.timestamp <= vif.rst ? 64'h1000 : vif.timestamp+64'd1;

    tx_command_queue #(.SYMBOL_COUNT(2)) queue_dut (
        .clk(clk),.rst(vif.rst),.tx_permitted(vif.tx_permitted),.epoch(vif.epoch),
        .pkt_context(vif.pkt_context),.pkt_read_fault(vif.pkt_read_fault),.active_symbols(vif.active_symbols),
        .send_valid(vif.send_valid),.send_ready(vif.send_ready),.send_req(vif.send_req),
        .send_rsp_valid(vif.send_rsp_valid),.send_rsp_ready(vif.send_rsp_ready),.send_rsp(vif.send_rsp),
        .send_reason(vif.send_reason),.send_successes(vif.send_successes),.send_rejections(vif.send_rejections),
        .ticket_id_exhausted(vif.ticket_id_exhausted),.tx_valid(vif.tx_valid),.tx_ready(vif.tx_ready),
        .tx_command(vif.tx_command),.tx_occupancy(vif.tx_occupancy)
    );
    tx_serializer #(.DATA_BYTES(16),.NETWORK(NETTSEND_TX_LAB)) serializer_dut (
        .clk(clk),.rst(vif.rst),.timestamp(vif.timestamp),.tx_permitted(vif.tx_permitted),.epoch(vif.epoch),
        .tx_valid(vif.tx_valid),.tx_ready(vif.tx_ready),.tx_command(vif.tx_command),
        .m_valid(vif.m_valid),.m_ready(vif.m_ready),.m_data(vif.m_data),.m_keep(vif.m_keep),
        .m_sop(vif.m_sop),.m_eop(vif.m_eop),.tx_busy(vif.tx_busy),.tx_launch(vif.tx_launch),
        .tx_complete(vif.tx_complete),.tx_launch_timestamp(vif.tx_launch_timestamp),
        .tx_launch_command(vif.tx_launch_command)
    );

    initial begin
        string test_name;
        vif.rst=1; vif.timestamp=0; vif.tx_permitted=1; vif.epoch=5;
        vif.pkt_context='0; vif.pkt_read_fault=NETTSEND_READ_OK;
        vif.send_valid=0; vif.send_req='0; vif.send_rsp_ready=1;
        vif.m_ready=0; vif.active_symbols[0]='0; vif.active_symbols[1]='0;
        uvm_config_db#(virtual ns_tx_if)::set(null,"uvm_test_top*","vif",vif);
        test_name="ns_tx_random_test"; void'($value$plusargs("UVM_TESTNAME=%s",test_name));
        run_test(test_name);
    end
endmodule
