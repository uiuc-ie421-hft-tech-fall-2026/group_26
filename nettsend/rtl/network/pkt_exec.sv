// Common synchronous read controller for PKT instructions and the ordinary-load view.
module pkt_exec
import nettsend_v1_pkg::*;
(
    input logic clk, rst,
    input logic start, consume, release_complete,
    input logic [31:0] base_offset, displacement,
    input pkt_width_t width,
    input message_context_t pkt_context,
    output logic req_valid,
    input logic req_ready,
    output pkt_request_t req,
    input logic rsp_valid,
    output logic rsp_ready,
    input pkt_response_t rsp,
    output logic done,
    output logic [31:0] data, offset,
    output pkt_fault_t fault, sticky_fault
);
    typedef enum logic [1:0] {IDLE, REQUEST, RESPONSE, RESULT} state_t;
    state_t state;
    logic signed [33:0] sum;
    pkt_fault_t preflight, result_fault;
    logic [31:0] result_data;
    logic response_captured, context_changed;

    // rs1 is an unsigned byte base. The displacement is a sign-extended imm12.
    assign sum = $signed({2'b00, base_offset}) + $signed({{2{displacement[31]}}, displacement});
    always_comb begin
        preflight = NETTSEND_READ_OK;
        if (!pkt_context.valid)
            preflight = NETTSEND_READ_NO_CONTEXT;
        else if (sum < 0)
            preflight = NETTSEND_READ_NEGATIVE;
        else if (sum[32])
            preflight = NETTSEND_READ_OVERFLOW;
        else if (!(width inside {NETTSEND_WIDTH_BYTE, NETTSEND_WIDTH_HALF, NETTSEND_WIDTH_WORD}) ||
                 ({1'b0, sum[31:0]} + {30'd0, width}) > {17'd0, pkt_context.descriptor.message_length})
            preflight = NETTSEND_READ_BOUNDS;
    end

    assign req_valid = !rst && state == REQUEST;
    assign rsp_ready = !rst && state == RESPONSE;
    assign done = !rst && state == RESULT;
    assign offset = req.offset;
    assign context_changed = !pkt_context.valid || pkt_context.context_generation != req.context_generation;
    assign fault = (response_captured && context_changed) ? NETTSEND_READ_STALE : result_fault;
    always_comb begin
        data = 0;
        if (fault == NETTSEND_READ_OK) begin
            case (req.width)
                NETTSEND_WIDTH_BYTE: data = {24'd0, result_data[7:0]};
                NETTSEND_WIDTH_HALF: data = {16'd0, result_data[15:0]};
                default: data = result_data;
            endcase
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= IDLE;
            req <= '0;
            result_data <= '0;
            result_fault <= NETTSEND_READ_OK;
            response_captured <= 0;
            sticky_fault <= NETTSEND_READ_OK;
        end else begin
            if (release_complete)
                sticky_fault <= NETTSEND_READ_OK;
            case (state)
                IDLE: if (start) begin
                    req <= '{context_generation: pkt_context.context_generation,
                             offset: sum[31:0], width: width};
                    result_data <= '0;
                    result_fault <= preflight;
                    response_captured <= 0;
                    state <= preflight == NETTSEND_READ_OK ? REQUEST : RESULT;
                end
                REQUEST: if (req_ready)
                    state <= RESPONSE;
                RESPONSE: if (rsp_valid) begin
                    response_captured <= 1;
                    result_fault <= (rsp.context_generation != req.context_generation || context_changed) ?
                                    NETTSEND_READ_STALE : rsp.fault;
                    result_data <= rsp.data;
                    state <= RESULT;
                end
                RESULT: if (consume) begin
                    if (fault != NETTSEND_READ_OK && (sticky_fault == NETTSEND_READ_OK || release_complete))
                        sticky_fault <= fault;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end

`ifndef SYNTHESIS
    assert property (@(posedge clk) disable iff (rst)
        req_valid && !req_ready |=> req_valid && $stable(req))
        else $fatal(1, "packet request changed under backpressure");
    assert property (@(posedge clk) disable iff (rst)
        done && !consume |=> done && $stable({result_data, result_fault, offset}))
        else $fatal(1, "packet completion changed before consumption");
`endif
endmodule
