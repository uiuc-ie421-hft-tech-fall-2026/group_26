// Boot the real linked program from synchronous TCM and capture its retirement.
module tb_elf;
    import rv32i_types::*;
    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    core_trace_t trace;
    core_events_t events;
    logic halted;
    logic [2:0] fault_code;
    logic [31:0] fault_pc, fault_inst, fault_value;
    logic [63:0] cycle_count, instret_count;

    cpu_tcm dut (
        .clk(clk), .rst(rst),
        .pkt_valid(1'b0), .pkt_len(16'd0), .pkt_pop(), .pkt_addr(), .pkt_rdata(32'd0),
        .pkt_context('0), .pkt_release_valid(), .pkt_release_ready(1'b0), .pkt_release(),
        .pkt_req_valid(), .pkt_req_ready(1'b0), .pkt_req(),
        .pkt_rsp_valid(1'b0), .pkt_rsp_ready(), .pkt_rsp('0),
        .pkt_read_fault(), .pkt_status(),
        .ticket_staging('0), .send_valid(), .send_ready(1'b0), .send_req(),
        .send_rsp_valid(1'b0), .send_rsp_ready(), .send_rsp('0),
        .mmio_addr(), .mmio_wdata(), .mmio_rmask(), .mmio_wmask(),
        .mmio_rdata('0), .mmio_resp(1'b0), .mmio_error(1'b0),
        .halted(halted), .fault_code(fault_code), .fault_pc(fault_pc),
        .fault_inst(fault_inst), .fault_value(fault_value),
        .cycle_count(cycle_count), .instret_count(instret_count), .trace(trace), .events(events)
    );
    core_checker checker_i (.*);

    initial begin
        string itcm_path, dtcm_path, trace_path, output_path;
        logic [31:0] exit_pc;
        int expected_exit;
        int trace_fd;
        if (!$value$plusargs("ITCM=%s", itcm_path) ||
            !$value$plusargs("DTCM=%s", dtcm_path) ||
            !$value$plusargs("TRACE=%s", trace_path) ||
            !$value$plusargs("DUMP=%s", output_path) ||
            !$value$plusargs("EXIT_PC=%h", exit_pc) ||
            !$value$plusargs("EXIT_STATUS=%d", expected_exit))
            $fatal(1, "missing ELF test input");

        $readmemh(itcm_path, dut.itcm.words);
        $readmemh(dtcm_path, dut.dtcm.words);
        trace_fd = $fopen(trace_path, "w");
        if (!trace_fd) $fatal(1, "cannot open trace");
        $fwrite(trace_fd, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");
        repeat (3) @(negedge clk);
        rst = 0;
        repeat (20000) begin
            @(posedge clk);
            if (halted)
                $fatal(1, "ELF fault %0d pc=%h inst=%h value=%h", fault_code, fault_pc, fault_inst, fault_value);
            if (trace.valid) begin
                $fwrite(trace_fd, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                    trace.order, trace.pc, trace.inst, trace.reg_write ? trace.rd : 0, trace.rd_data,
                    trace.mem_addr, trace.mem_rmask, trace.mem_wmask, trace.mem_write_data,
                    trace.mem_read_data, trace.pkt_pop);
                if (trace.pc == exit_pc) begin
                    if (trace.inst != 32'h0000006f || dut.cpu_pipeline_i.regfile.data[10] != unsigned'(expected_exit))
                        $fatal(1, "unexpected exit instruction/status");
                    $fclose(trace_fd);
                    @(negedge clk);
                    $writememh(output_path, dut.dtcm.words);
                    $display("PASS ELF exit pc=%h status=%0d cycles=%0d retired=%0d",
                             exit_pc, expected_exit, cycle_count, instret_count);
                    $finish;
                end
            end
        end
        $fatal(1, "timeout waiting for ELF exit marker");
    end
endmodule
