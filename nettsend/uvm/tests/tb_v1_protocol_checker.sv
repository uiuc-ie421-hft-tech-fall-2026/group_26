`timescale 1ns/1ps
module tb_v1_protocol_checker;
    import nettsend_v1_pkg::*;
    bit clk = 0;
    always #5 clk = ~clk;
    logic rst;
    logic pkt_req_valid, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready;
    logic release_valid, release_ready, send_valid, send_ready, send_rsp_valid, send_rsp_ready;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    release_request_t release_req;
    send_request_t send_req;
    send_response_t send_rsp;
    int unsigned errors;
    ns_v1_protocol_checker #(.REPORT_ERRORS(0)) checker_i (
        .clk(clk), .rst(rst), .pkt_req_valid(pkt_req_valid), .pkt_req_ready(pkt_req_ready),
        .pkt_req(pkt_req), .pkt_rsp_valid(pkt_rsp_valid), .pkt_rsp_ready(pkt_rsp_ready), .pkt_rsp(pkt_rsp),
        .release_valid(release_valid), .release_ready(release_ready), .release_req(release_req),
        .send_valid(send_valid), .send_ready(send_ready), .send_req(send_req),
        .send_rsp_valid(send_rsp_valid), .send_rsp_ready(send_rsp_ready), .send_rsp(send_rsp),
        .error_count(errors)
    );
    task automatic idle();
        pkt_req_valid = 0; pkt_req_ready = 0; pkt_rsp_valid = 0; pkt_rsp_ready = 0;
        release_valid = 0; release_ready = 0; send_valid = 0; send_ready = 0;
        send_rsp_valid = 0; send_rsp_ready = 0;
        pkt_req = '0; pkt_rsp = '0; release_req = '0; send_req = '0; send_rsp = '0;
    endtask
    task automatic step();
        @(posedge clk); #1;
        @(negedge clk);
    endtask
    task automatic expect_count(input int unsigned expected, input string scenario);
        if (errors != expected) $fatal(1, "%s: expected %0d errors, got %0d", scenario, expected, errors);
    endtask
    task automatic reset_protocol();
        idle(); rst = 1; step(); rst = 0;
    endtask

    initial begin
        rst = 1; idle();
        @(negedge clk); step(); rst = 0;

        // A request and response can each be held for multiple edges.
        pkt_req_valid = 1; pkt_req.context_generation = 7; pkt_req.width = NETTSEND_WIDTH_WORD;
        step(); step(); pkt_req_ready = 1; step();
        pkt_req_valid = 0; pkt_req_ready = 0;
        pkt_rsp_valid = 1; pkt_rsp.context_generation = 7; pkt_rsp.data = 32'h12345678;
        step(); step(); pkt_rsp_ready = 1; step();
        idle(); step(); expect_count(0, "legal stalled packet read");

        // Response without an older request, including a same-edge request.
        pkt_req_valid = 1; pkt_req_ready = 1; pkt_req.width = NETTSEND_WIDTH_BYTE;
        pkt_rsp_valid = 1; pkt_rsp_ready = 1; step();
        expect_count(1, "same-cycle unsolicited response");
        reset_protocol();

        // Reset cancels a pending request, so a new epoch starts cleanly.
        pkt_req_valid = 1; pkt_req_ready = 1; pkt_req.width = NETTSEND_WIDTH_HALF; step();
        reset_protocol();
        pkt_req_valid = 1; pkt_req_ready = 1; pkt_req.width = NETTSEND_WIDTH_BYTE;
        pkt_req.context_generation = 64'h100000002; step();
        pkt_req_valid = 0; pkt_req_ready = 0;
        pkt_rsp_valid = 1; pkt_rsp_ready = 1; pkt_rsp.context_generation = 64'h100000002; step();
        idle(); step(); expect_count(1, "reset cancellation");

        // Mutating a release while backpressured violates the hold rule.
        release_valid = 1; release_req.context_generation = 9; step();
        release_req.context_generation = 10; step();
        expect_count(2, "release changed under backpressure");
        reset_protocol();

        // A stale response and a fault with nonzero data are independent errors.
        pkt_req_valid = 1; pkt_req_ready = 1; pkt_req.width = NETTSEND_WIDTH_BYTE;
        pkt_req.context_generation = 10; step();
        pkt_req_valid = 0; pkt_req_ready = 0;
        pkt_rsp_valid = 1; pkt_rsp_ready = 1; pkt_rsp.context_generation = 11;
        pkt_rsp.fault = NETTSEND_READ_BOUNDS; pkt_rsp.data = 1; step();
        expect_count(4, "bad generation and fault data");
        reset_protocol();

        // Check a backpressured send result and legal full-queue rejection.
        send_valid = 1; send_ready = 1; send_req.context_generation = 25; step();
        send_valid = 0; send_ready = 0;
        send_rsp_valid = 1; send_rsp.context_generation = 25;
        send_rsp.success = 0; send_rsp.reason = NETTSEND_SEND_FULL; step();
        send_rsp_ready = 1; step(); idle(); step(); expect_count(4, "legal send rejection");

        send_valid = 1; send_ready = 1; send_req.context_generation = 26; step();
        send_valid = 0; send_rsp_valid = 1; send_rsp_ready = 1;
        send_rsp.context_generation = 26; send_rsp.success = 1; send_rsp.reason = NETTSEND_SEND_FULL; step();
        expect_count(5, "send reason mismatch");

        reset_protocol();
        pkt_req_valid = 1; pkt_req_ready = 1; pkt_req.width = NETTSEND_WIDTH_BYTE;
        pkt_req.context_generation = 30; step();
        pkt_req.context_generation = 31; step();
        expect_count(6, "duplicate outstanding read");
        reset_protocol();

        // New request and completion of the older request may share an edge.
        pkt_req_valid = 1; pkt_req_ready = 1; pkt_req.width = NETTSEND_WIDTH_BYTE;
        pkt_req.context_generation = 40; step();
        pkt_req.context_generation = 41;
        pkt_rsp_valid = 1; pkt_rsp_ready = 1; pkt_rsp.context_generation = 40; step();
        pkt_req_valid = 0; pkt_req_ready = 0; pkt_rsp.context_generation = 41; step();
        idle(); step(); expect_count(6, "back-to-back read completion");

        send_valid = 1; send_ready = 1; send_req.context_generation = 50; step();
        send_valid = 0; send_rsp_valid = 1; send_rsp.context_generation = 50;
        send_rsp.success = 1; send_rsp.reason = NETTSEND_SEND_OK; step();
        send_rsp.success = 0; send_rsp.reason = NETTSEND_SEND_FULL; step();
        expect_count(7, "send response changed under backpressure");
        $display("PASS version-1 protocol checker directed self-test");
        $finish;
    end
    initial begin #10000; $fatal(1, "checker self-test timeout"); end
endmodule
