// Directed unit tests for the shared packet read controller.
module tb_pkt_exec;
    import nettsend_v1_pkg::*;

    logic clk = 0;
    logic rst;
    always #5 clk = ~clk;

    logic start, consume, release_complete;
    logic [31:0] base_offset, displacement;
    pkt_width_t width;
    message_context_t pkt_context;
    logic req_valid, req_ready, rsp_valid, rsp_ready, done;
    pkt_request_t req;
    pkt_response_t rsp;
    logic [31:0] data, offset;
    pkt_fault_t fault, sticky_fault;
    int checks;

    pkt_exec dut (.*);

    task automatic tick();
        @(posedge clk); #1;
    endtask

    task automatic clear_inputs();
        start = 0;
        consume = 0;
        release_complete = 0;
        req_ready = 0;
        rsp_valid = 0;
        rsp = '0;
    endtask

    task automatic start_read(input logic [31:0] base, input logic [31:0] disp,
                              input pkt_width_t access_width, input bit context_valid,
                              input logic [15:0] length);
        @(negedge clk);
        base_offset = base;
        displacement = disp;
        width = access_width;
        pkt_context = '0;
        pkt_context.valid = context_valid;
        pkt_context.context_generation = 64'h1234;
        pkt_context.descriptor.message_length = length;
        start = 1;
        tick();
        start = 0;
    endtask

    task automatic expect_fault(input pkt_fault_t expected);
        if (!done || fault != expected || data != 0)
            $fatal(1, "expected preflight fault %0d, got done=%0b fault=%0d data=%08x",
                   expected, done, fault, data);
        if (req_valid) $fatal(1, "preflight failure issued a backend request");
        checks++;
        @(negedge clk); consume = 1;
        tick(); consume = 0;
        if (done) $fatal(1, "result did not clear after consume");
    endtask

    initial begin
        rst = 1;
        clear_inputs();
        base_offset = 0;
        displacement = 0;
        width = NETTSEND_WIDTH_BYTE;
        pkt_context = '0;
        checks = 0;
        repeat (3) tick();
        @(negedge clk); rst = 0;

        // A legal unaligned halfword preserves the request and holds the
        // response until the controller consumes it.
        start_read(1, 1, NETTSEND_WIDTH_HALF, 1, 8);
        if (!req_valid || req.offset != 2 || req.width != NETTSEND_WIDTH_HALF)
            $fatal(1, "legal request fields are wrong");
        checks++;
        repeat (2) begin
            tick();
            if (!req_valid || req.offset != 2) $fatal(1, "request changed under backpressure");
        end
        @(negedge clk); req_ready = 1;
        tick(); req_ready = 0;
        if (req_valid || !rsp_ready) $fatal(1, "request/response phase transition failed");
        @(negedge clk); rsp_valid = 1;
        rsp = '{context_generation: 64'h1234, data: 32'h89abcdef, fault: NETTSEND_READ_OK};
        tick(); rsp_valid = 0;
        if (!done || fault != NETTSEND_READ_OK || data != 32'h0000cdef || offset != 2)
            $fatal(1, "successful halfword response was not formatted correctly");
        checks++;
        tick();
        if (!done || data != 32'h0000cdef) $fatal(1, "result changed before consume");
        @(negedge clk); consume = 1;
        tick(); consume = 0;
        if (done) $fatal(1, "successful result failed to clear");

        // Signed underflow, exact-end bounds, one-byte overrun, and no context
        // all fail before issuing a request.
        start_read(0, 32'hffffffff, NETTSEND_WIDTH_BYTE, 1, 8);
        expect_fault(NETTSEND_READ_NEGATIVE);
        start_read(6, 0, NETTSEND_WIDTH_HALF, 1, 8);
        if (!req_valid) $fatal(1, "halfword ending exactly at message boundary rejected");
        checks++;
        @(negedge clk); rst = 1; tick();
        @(negedge clk); rst = 0;

        start_read(7, 0, NETTSEND_WIDTH_HALF, 1, 8);
        expect_fault(NETTSEND_READ_BOUNDS);
        start_read(0, 0, NETTSEND_WIDTH_BYTE, 0, 8);
        expect_fault(NETTSEND_READ_NO_CONTEXT);
        @(negedge clk); release_complete = 1;
        tick(); release_complete = 0;
        if (sticky_fault != NETTSEND_READ_OK) $fatal(1, "release did not clear bounds fault");

        // A mismatched response generation becomes STALE and sticky until the
        // owning message is released.
        start_read(0, 0, NETTSEND_WIDTH_WORD, 1, 8);
        @(negedge clk); req_ready = 1;
        tick(); req_ready = 0;
        @(negedge clk); rsp_valid = 1;
        rsp = '{context_generation: 64'h1235, data: 32'hfeedface, fault: NETTSEND_READ_OK};
        tick(); rsp_valid = 0;
        if (!done || fault != NETTSEND_READ_STALE || data != 0)
            $fatal(1, "stale response was not rejected");
        checks++;
        @(negedge clk); consume = 1;
        tick(); consume = 0;
        if (sticky_fault != NETTSEND_READ_STALE)
            $fatal(1, "stale fault was not made sticky: fault=%0d sticky=%0d", fault, sticky_fault);
        @(negedge clk); release_complete = 1;
        tick(); release_complete = 0;
        if (sticky_fault != NETTSEND_READ_OK) $fatal(1, "release did not clear sticky fault");
        checks++;

        // Reset cancels an accepted but unanswered transaction.
        start_read(0, 0, NETTSEND_WIDTH_BYTE, 1, 8);
        @(negedge clk); req_ready = 1;
        tick(); req_ready = 0;
        @(negedge clk); rst = 1;
        tick();
        if (req_valid || rsp_ready || done || sticky_fault != NETTSEND_READ_OK)
            $fatal(1, "reset did not cancel controller state");
        checks++;

        $display("PASS pkt_exec directed checks=%0d", checks);
        $finish;
    end
endmodule
