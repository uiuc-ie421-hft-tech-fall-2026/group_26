// NET.SEND admission and storage for immutable commands awaiting launch.
module tx_command_queue
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
#(
    parameter int DEPTH = NETTSEND_TX_COMMAND_DEPTH,
    parameter int SYMBOL_COUNT = 4,
    parameter logic [63:0] FIRST_TICKET_ID = 64'd1
) (
    input logic clk, rst,
    input logic tx_permitted,
    input logic [31:0] epoch,
    input message_context_t pkt_context,
    input pkt_fault_t pkt_read_fault,
    input feed_symbol_t active_symbols [SYMBOL_COUNT],
    input logic send_valid,
    output logic send_ready,
    input send_request_t send_req,
    output logic send_rsp_valid,
    input logic send_rsp_ready,
    output send_response_t send_rsp,
    output send_reason_t send_reason,
    output logic [63:0] send_successes, send_rejections,
    output logic ticket_id_exhausted,

    output logic tx_valid,
    input logic tx_ready,
    output ticket_command_t tx_command,
    output logic [15:0] tx_occupancy
);
    localparam int INDEX_BITS = DEPTH <= 1 ? 1 : $clog2(DEPTH);
    logic [INDEX_BITS-1:0] head, tail;
    ticket_command_t entries [DEPTH];
    logic pending, duplicate_valid;
    logic [31:0] last_epoch;
    logic [63:0] last_sequence, next_id;
    logic context_ok, limits_ok, mapped, duplicate, stale_queue, unavailable;
    logic attempt, enqueue, launch, flush, exhausting_now;
    send_reason_t reason;

    function automatic logic [INDEX_BITS-1:0] advance(input logic [INDEX_BITS-1:0] index);
        return index == INDEX_BITS'(DEPTH - 1) ? '0 : index + 1'b1;
    endfunction

    assign context_ok = pkt_context.valid && pkt_context.context_generation == send_req.context_generation &&
                        pkt_context.descriptor.epoch == epoch && pkt_read_fault == NETTSEND_READ_OK;
    always_comb begin
        mapped = 0;
        limits_ok = 0;
        for (int i = 0; i < SYMBOL_COUNT; i++)
            if (!mapped && active_symbols[i].enabled && active_symbols[i].locate == pkt_context.descriptor.stock_locate) begin
                mapped = 1;
                limits_ok = send_req.staging.price != 0 && send_req.staging.quantity != 0 &&
                            send_req.staging.price <= active_symbols[i].max_ticket_price &&
                            send_req.staging.quantity <= active_symbols[i].max_ticket_quantity;
            end
    end
    // Published RX descriptors are ordered by sequence within an epoch.
    assign duplicate = duplicate_valid && last_epoch == epoch &&
                       pkt_context.descriptor.feed_sequence <= last_sequence;
    assign send_ready = !rst && !pending;
    assign attempt = send_valid && send_ready;
    assign send_rsp_valid = !rst && pending;

    assign tx_command = tx_occupancy != 0 ? entries[head] : '0;
    assign stale_queue = tx_occupancy != 0 && tx_command.epoch != epoch;
    assign unavailable = !tx_permitted || ticket_id_exhausted || stale_queue;
    assign exhausting_now = attempt && !unavailable && context_ok && limits_ok && !duplicate && (&next_id);
    assign flush = unavailable || exhausting_now;
    assign tx_valid = !rst && !flush && tx_occupancy != 0;
    assign launch = tx_valid && tx_ready;

    always_comb begin
        if (flush) reason = NETTSEND_SEND_DISARMED;
        else if (!context_ok) reason = NETTSEND_SEND_BAD_CONTEXT;
        else if (!limits_ok) reason = NETTSEND_SEND_LIMITS;
        else if (duplicate) reason = NETTSEND_SEND_DUPLICATE;
        else if (tx_occupancy == 16'(DEPTH) && !launch) reason = NETTSEND_SEND_FULL;
        else reason = NETTSEND_SEND_OK;
    end
    assign enqueue = attempt && reason == NETTSEND_SEND_OK;

    always_ff @(posedge clk) begin
        if (rst) begin
            pending <= 0;
            send_rsp <= '0;
            send_reason <= NETTSEND_SEND_OK;
            send_successes <= 0;
            send_rejections <= 0;
            ticket_id_exhausted <= 0;
            next_id <= FIRST_TICKET_ID;
            duplicate_valid <= 0;
            last_epoch <= 0;
            last_sequence <= 0;
            head <= 0;
            tail <= 0;
            tx_occupancy <= 0;
        end else begin
            if (send_rsp_valid && send_rsp_ready) pending <= 0;
            if (attempt) begin
                pending <= 1;
                send_rsp <= '{context_generation: send_req.context_generation, success: enqueue, reason: reason};
                send_reason <= reason;
                if (enqueue) send_successes <= add_count(send_successes, 16'd1);
                else send_rejections <= add_count(send_rejections, 16'd1);
            end
            if (exhausting_now) ticket_id_exhausted <= 1;
            if (enqueue) begin
                entries[tail] <= '{
                    epoch: pkt_context.descriptor.epoch, trigger_sequence: pkt_context.descriptor.feed_sequence,
                    ticket_id: next_id, symbol: pkt_context.descriptor.symbol,
                    ingress_timestamp: pkt_context.descriptor.ingress_timestamp, staging: send_req.staging
                };
                next_id <= next_id + 64'd1;
                duplicate_valid <= 1;
                last_epoch <= epoch;
                last_sequence <= pkt_context.descriptor.feed_sequence;
            end
            if (flush) begin
                head <= 0;
                tail <= 0;
                tx_occupancy <= 0;
            end else begin
                if (enqueue) tail <= advance(tail);
                if (launch) head <= advance(head);
                case ({enqueue, launch})
                    2'b10: tx_occupancy <= tx_occupancy + 16'd1;
                    2'b01: tx_occupancy <= tx_occupancy - 16'd1;
                    default: ;
                endcase
            end
        end
    end

`ifndef SYNTHESIS
    initial assert (DEPTH >= 1 && DEPTH <= 65535 && SYMBOL_COUNT >= 1)
        else $fatal(1, "invalid TX queue dimensions");
    assert property (@(posedge clk) disable iff (rst) send_rsp_valid && !send_rsp_ready |=> send_rsp_valid && $stable(send_rsp))
        else $fatal(1, "SEND response changed under backpressure");
    assert property (@(posedge clk) disable iff (rst) tx_valid && !tx_ready |=> flush || (tx_valid && $stable(tx_command)))
        else $fatal(1, "TX head changed without launch or invalidation");
    assert property (@(posedge clk) disable iff (rst) tx_occupancy <= 16'(DEPTH))
        else $fatal(1, "TX queue overflow");
    assert property (@(posedge clk) disable iff (rst) enqueue |-> !flush && !(&next_id))
        else $fatal(1, "TX enqueue escaped invalidation or ticket ID bounds");
`endif
endmodule
