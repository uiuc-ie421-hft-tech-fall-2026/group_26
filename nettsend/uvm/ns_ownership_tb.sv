`timescale 1ns/1ps
module ns_ownership_tb;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    import ns_ownership_uvm_pkg::*;

    logic clk = 0;
    always #5 clk = ~clk;
    ns_ownership_if vif(clk);

    packet_ownership dut (
        .clk(clk), .rst(vif.rst),
        .alloc_valid(vif.alloc_valid), .alloc_ready(vif.alloc_ready),
        .alloc_slot(vif.alloc_slot), .alloc_generation(vif.alloc_generation),
        .write_valid(vif.write_valid), .write_ready(vif.write_ready), .write_error(vif.write_error),
        .write_slot(vif.write_slot), .write_generation(vif.write_generation),
        .write_offset(vif.write_offset), .write_data(vif.write_data), .write_keep(vif.write_keep),
        .discard_valid(vif.discard_valid), .discard_ready(vif.discard_ready),
        .discard_error(vif.discard_error), .discard_slot(vif.discard_slot),
        .discard_generation(vif.discard_generation),
        .group_valid(vif.group_valid), .group_ready(vif.group_ready), .group_error(vif.group_error),
        .group_slot(vif.group_slot), .group_generation(vif.group_generation), .group_size(vif.group_size),
        .desc_valid(vif.desc_valid), .desc_ready(vif.desc_ready), .desc_error(vif.desc_error),
        .descriptor(vif.descriptor), .commit_valid(vif.commit_valid), .abort_valid(vif.abort_valid),
        .commit_ready(vif.commit_ready), .abort_ready(vif.abort_ready),
        .pkt_context(vif.pkt_context), .pkt_req_valid(vif.pkt_req_valid),
        .pkt_req_ready(vif.pkt_req_ready), .pkt_req(vif.pkt_req),
        .pkt_rsp_valid(vif.pkt_rsp_valid), .pkt_rsp_ready(vif.pkt_rsp_ready), .pkt_rsp(vif.pkt_rsp),
        .pkt_release_valid(vif.pkt_release_valid), .pkt_release_ready(vif.pkt_release_ready),
        .release_stale(vif.release_stale), .pkt_release(vif.pkt_release),
        .frame_read_valid(vif.frame_read_valid), .frame_read_ready(vif.frame_read_ready),
        .frame_read_slot(vif.frame_read_slot), .frame_read_generation(vif.frame_read_generation),
        .frame_read_offset(vif.frame_read_offset), .frame_read_width(vif.frame_read_width),
        .frame_rsp_valid(vif.frame_rsp_valid), .frame_rsp_ready(vif.frame_rsp_ready),
        .frame_rsp_data(vif.frame_rsp_data), .frame_rsp_fault(vif.frame_rsp_fault),
        .occupancy(vif.occupancy), .generation_exhausted(vif.generation_exhausted)
    );

    initial begin
        string test_name;
        vif.rst = 1;
        uvm_config_db#(virtual ns_ownership_if)::set(null, "uvm_test_top*", "vif", vif);
        test_name = "ns_ownership_random_test";
        void'($value$plusargs("UVM_TESTNAME=%s", test_name));
        run_test(test_name);
    end
endmodule
