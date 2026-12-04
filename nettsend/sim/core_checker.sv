// Independent edge-count/retirement scoreboard and actual-effect correlation.
module core_checker #(
    parameter string CSR_PATH = "sim/obj_pipeline/csr.csv",
    parameter logic [63:0] CYCLE_RESET_VALUE = 0,
    parameter logic [63:0] INSTRET_RESET_VALUE = 0
) (
    input logic clk, rst, halted,
    input logic [63:0] cycle_count, instret_count,
    input rv32i_types::core_trace_t trace,
    input rv32i_types::core_events_t events
);
    logic [63:0] expected_cycles, expected_instret, expected_order;
    logic [63:0] memory_ids[$], packet_ids[$], pop_ids[$], enqueue_ids[$];
    logic [63:0] popped;
    int fd;
    string path;
    initial begin
        path = CSR_PATH;
        void'($value$plusargs("CSR_EVENTS=%s", path));
        fd = $fopen(path, "w");
        if (!fd) $fatal(1, "cannot create CSR timing reference %s", path);
        $fwrite(fd, "order,cycle,instret\n");
    end
    final $fclose(fd);

    always @(posedge clk) begin
        if (rst) begin
            expected_cycles = CYCLE_RESET_VALUE;
            expected_instret = INSTRET_RESET_VALUE;
            expected_order = 0;
            memory_ids.delete(); packet_ids.delete(); pop_ids.delete();
            enqueue_ids.delete();
            assert (!trace.valid && !events.mem_complete && !events.pkt_pop && !events.csr_sample && !events.ticket_enqueue)
                else $fatal(1, "event escaped reset");
        end else begin
            assert (cycle_count == expected_cycles && instret_count == expected_instret)
                else $fatal(1, "counter differs from independently counted clock/retirement events");
            if (halted) begin
                assert (!trace.valid && !events.mem_complete && !events.pkt_pop && !events.csr_sample && !events.ticket_enqueue)
                    else $fatal(1, "effect after halt");
                assert (memory_ids.size() == 0 && packet_ids.size() == 0 && pop_ids.size() == 0 && enqueue_ids.size() == 0)
                    else $fatal(1, "side effect had no retirement");
            end
            if (events.mem_complete) memory_ids.push_back(events.mem_order);
            if (events.pkt_read) packet_ids.push_back(events.pkt_order);
            if (events.pkt_pop) pop_ids.push_back(events.pkt_order);
            if (events.ticket_enqueue) enqueue_ids.push_back(events.pkt_order);
            if (events.csr_sample) begin
                // CSR is serialized: every older instruction has retired.
                assert (events.csr_order == expected_order)
                    else $fatal(1, "CSR observed before older retirement");
                $fwrite(fd, "%0d,%016x,%016x\n", events.csr_order, expected_cycles, expected_instret);
                $fflush(fd);
            end
            if (trace.valid) begin
                assert (trace.order == expected_order) else $fatal(1, "duplicate/skipped retirement");
                if (trace.mem_complete) begin
                    assert (memory_ids.size() != 0) else $fatal(1, "fabricated memory completion");
                    popped = memory_ids.pop_front();
                    assert (popped == trace.order) else $fatal(1, "memory completion identity mismatch");
                end
                if (trace.pkt_read) begin
                    assert (packet_ids.size() != 0) else $fatal(1, "fabricated packet read");
                    popped = packet_ids.pop_front();
                    assert (popped == trace.order) else $fatal(1, "packet read identity mismatch");
                end
                if (trace.pkt_pop) begin
                    assert (pop_ids.size() != 0) else $fatal(1, "fabricated packet release");
                    popped = pop_ids.pop_front();
                    assert (popped == trace.order) else $fatal(1, "packet release identity mismatch");
                end
                if (trace.ticket_enqueue) begin
                    assert (enqueue_ids.size() != 0) else $fatal(1, "fabricated ticket enqueue");
                    popped = enqueue_ids.pop_front();
                    assert (popped == trace.order) else $fatal(1, "ticket enqueue identity mismatch");
                end
                expected_order = expected_order + 1;
                expected_instret = expected_instret + 1;
            end
            expected_cycles = expected_cycles + 1;
        end
    end
endmodule
