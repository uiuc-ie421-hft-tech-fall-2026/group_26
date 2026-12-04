`timescale 1ns/1ps
module ns_cpu_tb;
    import uvm_pkg::*;
    import rv32i_types::*;
    import ns_cpu_uvm_pkg::*;

    parameter logic [63:0] CYCLE_RESET_VALUE = 0;
    parameter logic [63:0] INSTRET_RESET_VALUE = 0;
    bit clk = 0;
    always #5 clk = ~clk;
    ns_cpu_if vif(clk);
    core_trace_t trace;
    core_events_t events;

    cpu_pipeline #(.CYCLE_RESET_VALUE(CYCLE_RESET_VALUE),
                   .INSTRET_RESET_VALUE(INSTRET_RESET_VALUE)) dut (
        .clk(clk), .rst(vif.rst),
        .imem_addr(vif.imem_addr), .imem_rmask(vif.imem_rmask),
        .imem_rdata(vif.imem_rdata), .imem_resp(vif.imem_resp), .imem_error(vif.imem_error),
        .dmem_addr(vif.dmem_addr), .dmem_rmask(vif.dmem_rmask), .dmem_wmask(vif.dmem_wmask),
        .dmem_wdata(vif.dmem_wdata), .dmem_rdata(vif.dmem_rdata),
        .dmem_resp(vif.dmem_resp), .dmem_error(vif.dmem_error),
        .pkt_valid(vif.pkt_valid), .pkt_len(vif.pkt_len), .pkt_pop(vif.pkt_pop),
        .pkt_addr(vif.pkt_addr), .pkt_rdata(vif.pkt_rdata),
        // Keep the version-1 request/release/send interface explicitly idle:
        // this environment currently verifies the legacy packet-window ISA.
        .pkt_context('0), .pkt_release_valid(), .pkt_release_ready(1'b1), .pkt_release(),
        .pkt_req_valid(), .pkt_req_ready(1'b1), .pkt_req(), .pkt_rsp_valid(1'b0),
        .pkt_rsp_ready(), .pkt_rsp('0), .pkt_read_fault(), .pkt_status(),
        .ticket_staging('0), .send_valid(), .send_ready(1'b1), .send_req(),
        .send_rsp_valid(1'b0), .send_rsp_ready(), .send_rsp('0),
        .halted(vif.halted), .fault_code(vif.fault_code), .fault_pc(vif.fault_pc),
        .fault_inst(vif.fault_inst), .fault_value(vif.fault_value),
        .cycle_count(vif.cycle_count), .instret_count(vif.instret_count), .trace(trace), .events(events)
    );

    // Independent edge counters and completion-to-retirement correlation.
    // This is the same checker used by the existing core-contract regression.
    core_checker #(.CSR_PATH("uvm_checker_csr.csv"),
                   .CYCLE_RESET_VALUE(CYCLE_RESET_VALUE),
                   .INSTRET_RESET_VALUE(INSTRET_RESET_VALUE)) checker_i (
        .clk(clk), .rst(vif.rst), .halted(vif.halted),
        .cycle_count(vif.cycle_count), .instret_count(vif.instret_count),
        .trace(trace), .events(events)
    );

    assign vif.trace_valid = trace.valid;
    assign vif.trace_order = trace.order;
    assign vif.trace_pc = trace.pc;
    assign vif.trace_next_pc = trace.next_pc;
    assign vif.trace_inst = trace.inst;
    assign vif.trace_reg_write = trace.reg_write;
    assign vif.trace_rd = trace.rd;
    assign vif.trace_rd_data = trace.rd_data;
    assign vif.trace_mem_complete = trace.mem_complete;
    assign vif.trace_mem_addr = trace.mem_addr;
    assign vif.trace_mem_write_data = trace.mem_write_data;
    assign vif.trace_mem_read_data = trace.mem_read_data;
    assign vif.trace_mem_rmask = trace.mem_rmask;
    assign vif.trace_mem_wmask = trace.mem_wmask;
    assign vif.trace_pkt_read = trace.pkt_read;
    assign vif.trace_pkt_pop = trace.pkt_pop;
    assign vif.trace_ticket_enqueue = trace.ticket_enqueue;
    assign vif.trace_pkt_offset = trace.pkt_offset;
    assign vif.event_mem_complete = events.mem_complete;
    assign vif.event_mem_order = events.mem_order;
    assign vif.event_pkt_read = events.pkt_read;
    assign vif.event_pkt_pop = events.pkt_pop;
    assign vif.event_pkt_order = events.pkt_order;
    assign vif.event_csr_sample = events.csr_sample;
    assign vif.event_csr_order = events.csr_order;
    assign vif.event_csr_address = events.csr_address;
    assign vif.event_ticket_enqueue = events.ticket_enqueue;

    // Packet fixtures are loaded by the selected test after UVM construction;
    // the default remains empty unless a test or sequence supplies frames.
    initial begin
        string test_name;
        test_name = "ns_cpu_test";
        vif.rst = 1;
        uvm_config_db#(virtual ns_cpu_if)::set(null, "uvm_test_top*", "vif", vif);
        uvm_config_db#(logic [63:0])::set(null, "uvm_test_top", "cycle_reset_value", CYCLE_RESET_VALUE);
        uvm_config_db#(logic [63:0])::set(null, "uvm_test_top", "instret_reset_value", INSTRET_RESET_VALUE);
        void'($value$plusargs("UVM_TESTNAME=%s", test_name));
        run_test(test_name);
    end
endmodule
