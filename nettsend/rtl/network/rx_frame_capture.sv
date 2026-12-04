// Capture owns a filling slot until it hands off or discards the frame.
// Downstream backpressure holds the completed-frame record while ingress continues.
module rx_frame_capture
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
#(
    parameter int DATA_BYTES = 16,
    parameter int MAX_FRAME_BYTES = NETTSEND_MAX_FRAME_BYTES
) (
    input logic clk, rst,
    input logic [63:0] timestamp,
    input logic s_valid,
    output logic s_ready,
    input logic [8*DATA_BYTES-1:0] s_data,
    input logic [DATA_BYTES-1:0] s_keep,
    input logic s_sop, s_eop, s_mac_error,
    input logic [31:0] s_status,

    output logic alloc_valid,
    input logic alloc_ready,
    input logic [7:0] alloc_slot,
    input logic [63:0] alloc_generation,
    output logic write_valid,
    input logic write_ready, write_error,
    output logic [7:0] write_slot,
    output logic [63:0] write_generation,
    output logic [15:0] write_offset,
    output logic [8*DATA_BYTES-1:0] write_data,
    output logic [DATA_BYTES-1:0] write_keep,
    output logic discard_valid,
    input logic discard_ready, discard_error,
    output logic [7:0] discard_slot,
    output logic [63:0] discard_generation,

    output logic frame_valid,
    input logic frame_ready,
    output captured_frame_t frame,
    output rx_stats_t stats,
    output logic capture_busy,
    output logic [31:0] drop_fault
);
    typedef struct packed {
        logic overflow, oversize, malformed, mac_error, internal_error;
    } drop_reasons_t;

    logic beat_valid, beat_sop, beat_eop, beat_mac_error, beat_bad_keep;
    logic [15:0] beat_bytes;
    logic [31:0] beat_status;
    logic in_frame, leased, frame_pending, discard_pending;
    logic lease_available, handoff_space, discard_space, discard_failed;
    logic write_candidate, end_frame, keep_frame, reclaim;
    logic [16:0] next_length;
    logic [31:0] faults, fault_q;
    captured_frame_t active, current;
    drop_reasons_t reasons, ingress_errors, next_reasons;

    rx_stream_adapter #(.DATA_BYTES(DATA_BYTES)) adapter (
        .rst(rst), .s_valid(s_valid), .s_ready(s_ready), .s_data(s_data), .s_keep(s_keep),
        .s_sop(s_sop), .s_eop(s_eop), .s_mac_error(s_mac_error), .s_status(s_status),
        .beat_valid(beat_valid), .beat_data(write_data), .beat_keep(write_keep), .beat_bytes(beat_bytes),
        .beat_sop(beat_sop), .beat_eop(beat_eop), .beat_mac_error(beat_mac_error),
        .beat_bad_keep(beat_bad_keep), .beat_status(beat_status)
    );

    function automatic logic [63:0] increment(input logic [63:0] count);
        return (&count) ? count : count + 64'd1;
    endfunction

    assign next_length = {1'b0, write_offset} + {1'b0, beat_bytes};
    assign frame_valid = !rst && frame_pending;
    assign discard_valid = !rst && discard_pending;
    assign handoff_space = !frame_pending || frame_ready;
    assign discard_space = !discard_pending || discard_ready;
    assign discard_failed = discard_valid && discard_ready && discard_error;
    assign capture_busy = !rst && (in_frame || frame_pending || discard_pending);
    assign drop_fault = rst ? 32'd0 : fault_q;

    always_comb begin
        ingress_errors = in_frame ? reasons : '0;
        ingress_errors.malformed |= beat_bad_keep || (beat_sop == in_frame);
        ingress_errors.oversize |= next_length > 17'(MAX_FRAME_BYTES);
        ingress_errors.mac_error |= beat_mac_error;
    end

    // Allocation is attempted only at frame start. If a resource is unavailable,
    // consume through EOP without trying to capture the remaining suffix.
    assign alloc_valid = beat_valid && !in_frame && ingress_errors == '0 && handoff_space && discard_space;
    assign lease_available = in_frame ? leased : (alloc_valid && alloc_ready);
    assign write_slot = in_frame ? active.slot : alloc_slot;
    assign write_generation = in_frame ? active.generation : alloc_generation;
    assign write_offset = in_frame ? active.length : 16'd0;
    assign write_candidate = beat_valid && lease_available && ingress_errors == '0;
    // The owner computes ready independently of valid. A blocked write on this
    // non-stallable stream is an overflow, with no partial request left behind.
    assign write_valid = write_candidate && write_ready;

    always_comb begin
        next_reasons = ingress_errors;
        next_reasons.overflow |= (!in_frame && ingress_errors == '0 && !lease_available) ||
                                 (write_candidate && !write_ready);
        next_reasons.internal_error |= write_valid && write_error;
        current.slot = write_slot;
        current.generation = write_generation;
        current.length = next_length > 17'(MAX_FRAME_BYTES) ? 16'(MAX_FRAME_BYTES + 1) : next_length[15:0];
        current.ingress_timestamp = in_frame ? active.ingress_timestamp : timestamp;
        current.status = (in_frame ? active.status : 32'd0) | beat_status;
    end

    assign end_frame = beat_valid && beat_eop;
    assign keep_frame = end_frame && next_reasons == '0;
    assign reclaim = end_frame && !keep_frame && lease_available;
    assign faults = ((end_frame && next_reasons.overflow) ? NETTSEND_FEED_FAULT_OVERFLOW : 32'd0) |
                    ((end_frame && (next_reasons.oversize || next_reasons.malformed)) ?
                        NETTSEND_FEED_FAULT_LENGTH : 32'd0) |
                    ((end_frame && next_reasons.mac_error) ? NETTSEND_FEED_FAULT_MAC : 32'd0) |
                    ((discard_failed || (end_frame && next_reasons.internal_error)) ?
                        NETTSEND_FEED_FAULT_INTERNAL : 32'd0);

    always_ff @(posedge clk) begin
        if (rst) begin
            in_frame <= 0;
            leased <= 0;
            active <= '0;
            reasons <= '0;
            frame_pending <= 0;
            frame <= '0;
            discard_pending <= 0;
            discard_slot <= 0;
            discard_generation <= 0;
            stats <= '0;
            fault_q <= 0;
        end else begin
            if (beat_valid) begin
                in_frame <= !beat_eop;
                leased <= !beat_eop && lease_available;
                active <= current;
                reasons <= next_reasons;
            end

            if (frame_valid && frame_ready)
                frame_pending <= 0;
            if (keep_frame) begin
                frame_pending <= 1;
                frame <= current;
                stats.captured <= increment(stats.captured);
            end
            if (discard_valid && discard_ready)
                discard_pending <= 0;
            if (reclaim) begin
                discard_pending <= 1;
                discard_slot <= current.slot;
                discard_generation <= current.generation;
            end

            if (end_frame) begin
                stats.frames <= increment(stats.frames);
                if (next_reasons.overflow) stats.overflow <= increment(stats.overflow);
                if (next_reasons.oversize) stats.oversize <= increment(stats.oversize);
                if (next_reasons.malformed) stats.malformed <= increment(stats.malformed);
                if (next_reasons.mac_error) stats.mac_errors <= increment(stats.mac_errors);
                if (next_reasons.malformed || next_reasons.oversize || next_reasons.mac_error)
                    stats.invalid_frames <= increment(stats.invalid_frames);
            end
            if ((faults & NETTSEND_FEED_FAULT_INTERNAL) != 0)
                stats.internal_errors <= increment(stats.internal_errors);
            fault_q <= faults;
        end
    end

`ifndef SYNTHESIS
    initial assert (MAX_FRAME_BYTES > 0 && MAX_FRAME_BYTES <= 65532)
        else $fatal(1, "invalid receive frame limit");
    assert property (@(posedge clk) disable iff (rst)
        frame_valid && !frame_ready |=> frame_valid && $stable(frame))
        else $fatal(1, "captured frame changed under backpressure");
    assert property (@(posedge clk) disable iff (rst)
        discard_valid && !discard_ready |=> discard_valid && $stable({discard_slot, discard_generation}))
        else $fatal(1, "discard token changed under backpressure");
    assert property (@(posedge clk) disable iff (rst)
        keep_frame |-> lease_available && handoff_space && write_valid && !write_error)
        else $fatal(1, "handed off a frame without an owned, complete write");
    assert property (@(posedge clk) disable iff (rst)
        reclaim |-> discard_space)
        else $fatal(1, "no space for a rejected frame's discard");
`endif
endmodule
