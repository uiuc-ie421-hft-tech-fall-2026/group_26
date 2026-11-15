// Passive protocol checks for future version-1 CPU/packet-unit integration.
// All checks are sampled at the rising edge. No UVM dependency or DUT drive.
module ns_v1_protocol_checker #(
    parameter bit CHECK_GENERATION = 1,
    parameter bit REPORT_ERRORS = 1
) (
    input logic clk, rst,
    input logic pkt_req_valid, pkt_req_ready,
    input nettsend_v1_pkg::pkt_request_t pkt_req,
    input logic pkt_rsp_valid, pkt_rsp_ready,
    input nettsend_v1_pkg::pkt_response_t pkt_rsp,
    input logic release_valid, release_ready,
    input nettsend_v1_pkg::release_request_t release_req,
    input logic send_valid, send_ready,
    input nettsend_v1_pkg::send_request_t send_req,
    input logic send_rsp_valid, send_rsp_ready,
    input nettsend_v1_pkg::send_response_t send_rsp,
    output int unsigned error_count
);
    import nettsend_v1_pkg::*;

    bit read_pending = 0, send_pending = 0;
    logic [63:0] read_generation, send_generation;
    bit hold_read_req = 0, hold_read_rsp = 0, hold_release = 0;
    bit hold_send_req = 0, hold_send_rsp = 0;
    pkt_request_t prev_read_req;
    pkt_response_t prev_read_rsp;
    release_request_t prev_release;
    send_request_t prev_send_req;
    send_response_t prev_send_rsp;

    task automatic fail(input string message);
        error_count = error_count + 1;
        if (REPORT_ERRORS) $error("v1 protocol: %s", message);
    endtask

    initial error_count = 0;

    always @(posedge clk) begin : check_protocol
        bit read_accept, read_complete, send_accept, send_complete;
        if (rst) begin
            // Reset cancels obligations and disables hold checks across epochs.
            read_pending = 0; send_pending = 0;
            hold_read_req = 0; hold_read_rsp = 0; hold_release = 0;
            hold_send_req = 0; hold_send_rsp = 0;
        end else begin
            if ($isunknown({pkt_req_valid, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready,
                            release_valid, release_ready, send_valid, send_ready,
                            send_rsp_valid, send_rsp_ready}))
                fail("unknown valid/ready signal");
            if (pkt_req_valid && $isunknown(pkt_req)) fail("unknown packet request payload");
            if (pkt_rsp_valid && $isunknown(pkt_rsp)) fail("unknown packet response payload");
            if (release_valid && $isunknown(release_req)) fail("unknown release payload");
            if (send_valid && $isunknown(send_req)) fail("unknown send request payload");
            if (send_rsp_valid && $isunknown(send_rsp)) fail("unknown send response payload");

            if (hold_read_req && (pkt_req_valid !== 1'b1 || pkt_req !== prev_read_req))
                fail("packet request changed while stalled");
            if (hold_read_rsp && (pkt_rsp_valid !== 1'b1 || pkt_rsp !== prev_read_rsp))
                fail("packet response changed while stalled");
            if (hold_release && (release_valid !== 1'b1 || release_req !== prev_release))
                fail("release request changed while stalled");
            if (hold_send_req && (send_valid !== 1'b1 || send_req !== prev_send_req))
                fail("send request changed while stalled");
            if (hold_send_rsp && (send_rsp_valid !== 1'b1 || send_rsp !== prev_send_rsp))
                fail("send response changed while stalled");

            read_accept = (pkt_req_valid === 1'b1 && pkt_req_ready === 1'b1);
            read_complete = (pkt_rsp_valid === 1'b1 && pkt_rsp_ready === 1'b1);
            send_accept = (send_valid === 1'b1 && send_ready === 1'b1);
            send_complete = (send_rsp_valid === 1'b1 && send_rsp_ready === 1'b1);

            if (pkt_req_valid && !(pkt_req.width inside {NETTSEND_WIDTH_BYTE, NETTSEND_WIDTH_HALF, NETTSEND_WIDTH_WORD}))
                fail("invalid packet read width");
            if (pkt_rsp_valid) begin
                if (!read_pending) fail("packet response without an earlier accepted request");
                if (read_pending && CHECK_GENERATION && pkt_rsp.context_generation !== read_generation)
                    fail("packet response generation mismatch");
                if (pkt_rsp.fault != NETTSEND_READ_OK && pkt_rsp.data !== 32'd0)
                    fail("faulted packet response has nonzero data");
            end
            if (read_accept && read_pending && !read_complete)
                fail("second packet request accepted before prior response consumption");
            if (send_rsp_valid) begin
                if (!send_pending) fail("send response without an earlier accepted request");
                if (send_pending && CHECK_GENERATION && send_rsp.context_generation !== send_generation)
                    fail("send response generation mismatch");
                if ((send_rsp.success && send_rsp.reason != NETTSEND_SEND_OK) ||
                    (!send_rsp.success && send_rsp.reason == NETTSEND_SEND_OK))
                    fail("send success and reason disagree");
            end
            if (send_accept && send_pending && !send_complete)
                fail("second send accepted before prior response consumption");

            // An old response may be consumed at the same edge as a new request.
            // A response with no old request is still illegal even in that case.
            if (read_complete && read_pending) read_pending = 0;
            if (read_accept) begin read_pending = 1; read_generation = pkt_req.context_generation; end
            if (send_complete && send_pending) send_pending = 0;
            if (send_accept) begin send_pending = 1; send_generation = send_req.context_generation; end

            hold_read_req = pkt_req_valid === 1'b1 && pkt_req_ready === 1'b0;
            hold_read_rsp = pkt_rsp_valid === 1'b1 && pkt_rsp_ready === 1'b0;
            hold_release = release_valid === 1'b1 && release_ready === 1'b0;
            hold_send_req = send_valid === 1'b1 && send_ready === 1'b0;
            hold_send_rsp = send_rsp_valid === 1'b1 && send_rsp_ready === 1'b0;
            prev_read_req = pkt_req; prev_read_rsp = pkt_rsp; prev_release = release_req;
            prev_send_req = send_req; prev_send_rsp = send_rsp;
        end
    end
endmodule
