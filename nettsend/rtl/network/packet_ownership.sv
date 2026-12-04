// Receive-side ownership boundary. A frame producer fills a slot, reserves
// space for a validated descriptor group, and commits that group atomically.
module packet_ownership
import nettsend_v1_pkg::*;
#(
    parameter int SLOT_COUNT = NETTSEND_FRAME_SLOTS,
    parameter int SLOT_BYTES = NETTSEND_FRAME_SLOT_BYTES,
    parameter int DESC_DEPTH = NETTSEND_RX_DESCRIPTOR_DEPTH,
    parameter logic [63:0] SLOT_GENERATION_RESET = 64'd0,
    parameter logic [63:0] CONTEXT_GENERATION_RESET = 64'd0,
    parameter int WRITE_BYTES = 4
) (
    input logic clk, rst,
    input logic alloc_valid,
    output logic alloc_ready,
    output logic [7:0] alloc_slot,
    output logic [63:0] alloc_generation,

    input logic write_valid,
    output logic write_ready, write_error,
    input logic [7:0] write_slot,
    input logic [63:0] write_generation,
    input logic [15:0] write_offset,
    input logic [8*WRITE_BYTES-1:0] write_data,
    input logic [WRITE_BYTES-1:0] write_keep,

    input logic discard_valid,
    output logic discard_ready, discard_error,
    input logic [7:0] discard_slot,
    input logic [63:0] discard_generation,

    input logic group_valid,
    output logic group_ready, group_error,
    input logic [7:0] group_slot,
    input logic [63:0] group_generation,
    input logic [15:0] group_size,
    input logic desc_valid,
    output logic desc_ready, desc_error,
    input message_descriptor_t descriptor,
    input logic commit_valid, abort_valid,
    output logic commit_ready, abort_ready,

    output message_context_t pkt_context,
    input logic pkt_req_valid,
    output logic pkt_req_ready,
    input pkt_request_t pkt_req,
    output logic pkt_rsp_valid,
    input logic pkt_rsp_ready,
    output pkt_response_t pkt_rsp,
    input logic pkt_release_valid,
    output logic pkt_release_ready, release_stale,
    input release_request_t pkt_release,

    input logic frame_read_valid,
    output logic frame_read_ready,
    input logic [7:0] frame_read_slot,
    input logic [63:0] frame_read_generation,
    input logic [15:0] frame_read_offset,
    input pkt_width_t frame_read_width,
    output logic frame_rsp_valid,
    input logic frame_rsp_ready,
    output logic [31:0] frame_rsp_data,
    output pkt_fault_t frame_rsp_fault,

    output logic [15:0] occupancy,
    output logic generation_exhausted
);
    localparam int INDEX_BITS = SLOT_COUNT <= 1 ? 1 : $clog2(SLOT_COUNT);
    localparam int WRITE_ALIGN_BITS = $clog2(WRITE_BYTES);
    logic [SLOT_COUNT-1:0] filling;
    logic [63:0] generations [SLOT_COUNT];
    logic [15:0] written [SLOT_COUNT], references [SLOT_COUNT];
    logic [7:0] reserved_slot;
    logic [63:0] reserved_generation, context_generation;
    logic [15:0] group_count, sealed_length;
    logic staging, can_reserve, stage_space, group_complete;
    logic seal, publish, abort_stage, discard, pop, release_accept;
    logic slot_exhausted, context_exhausted, possession_ok;
    logic [15:0] write_size;
    logic first_write;
    logic [31:0] read_data;
    logic req_accept, rsp_pending, frame_accept, frame_pending, favor_frame, memory_read, frame_write_conflict;
    pkt_fault_t req_fault, rsp_fault, frame_fault, saved_frame_fault;
    logic [63:0] rsp_generation;
    message_descriptor_t head_descriptor;

    function automatic logic filling_token(input logic [7:0] slot, input logic [63:0] generation);
        if (int'(slot) >= SLOT_COUNT)
            return 0;
        return filling[INDEX_BITS'(slot)] && generations[INDEX_BITS'(slot)] == generation;
    endfunction

    // The receive source can write its first beat on the allocation edge.
    assign first_write = alloc_valid && alloc_ready &&
                         write_slot == alloc_slot && write_generation == alloc_generation;
    assign write_size = 16'($countones(write_keep));

    always_comb begin
        write_error = 1;
        if (first_write || filling_token(write_slot, write_generation))
            write_error = write_keep == '0 || (write_keep & (write_keep + 1'b1)) != '0 ||
                          write_offset[WRITE_ALIGN_BITS-1:0] != 0 ||
                          write_offset != (first_write ? 16'd0 : written[INDEX_BITS'(write_slot)]) ||
                          int'(write_offset) + int'(write_size) > SLOT_BYTES;
    end

    assign group_error = !filling_token(group_slot, group_generation) || int'(group_size) > DESC_DEPTH;
    assign group_ready = !rst && !staging && (group_error || can_reserve);
    assign seal = group_valid && group_ready && !group_error;

    assign discard_error = !filling_token(discard_slot, discard_generation);
    assign discard_ready = !rst && !(seal && group_slot == discard_slot);
    assign discard = discard_valid && discard_ready && !discard_error;
    // A seal/discard takes priority on the same slot. Other slots can write.
    assign write_ready = !rst && !(seal && group_slot == write_slot) &&
                         !(discard && discard_slot == write_slot);

    assign desc_error = descriptor.slot != reserved_slot ||
                        descriptor.slot_generation != reserved_generation ||
                        descriptor.message_length == 0 ||
                        int'(descriptor.message_offset) + int'(descriptor.message_length) > int'(sealed_length);
    assign desc_ready = !rst && stage_space && !abort_valid;
    assign abort_ready = !rst && staging;
    assign abort_stage = abort_valid && abort_ready;
    assign commit_ready = !rst && group_complete && !abort_valid &&
                          (group_count == 0 || occupancy != 0 ||
                           (!(&context_generation) && (!pkt_release_valid || release_accept)));
    assign publish = commit_valid && commit_ready;

    assign pkt_context.valid = !rst && occupancy != 0;
    assign pkt_context.context_generation = context_generation;
    assign pkt_context.descriptor = head_descriptor;
    assign generation_exhausted = slot_exhausted || context_exhausted;

    always_comb begin
        possession_ok = 0;
        if (int'(head_descriptor.slot) < SLOT_COUNT)
            possession_ok = references[INDEX_BITS'(head_descriptor.slot)] != 0 &&
                            generations[INDEX_BITS'(head_descriptor.slot)] == head_descriptor.slot_generation;
        req_fault = NETTSEND_READ_OK;
        if (pkt_req.context_generation != context_generation)
            req_fault = NETTSEND_READ_STALE;
        else if (!pkt_context.valid)
            req_fault = NETTSEND_READ_NO_CONTEXT;
        else if (!possession_ok)
            req_fault = NETTSEND_READ_STALE;
        else if (!(pkt_req.width inside {NETTSEND_WIDTH_BYTE, NETTSEND_WIDTH_HALF, NETTSEND_WIDTH_WORD}) ||
                 {1'b0, pkt_req.offset} + {30'd0, pkt_req.width} > {17'd0, head_descriptor.message_length})
            req_fault = NETTSEND_READ_BOUNDS;
    end

    always_comb begin
        frame_fault = NETTSEND_READ_STALE;
        if (filling_token(frame_read_slot, frame_read_generation)) begin
            frame_fault = NETTSEND_READ_OK;
            if (!(frame_read_width inside {NETTSEND_WIDTH_BYTE, NETTSEND_WIDTH_HALF, NETTSEND_WIDTH_WORD}) ||
                {1'b0, frame_read_offset} + 17'(frame_read_width) > {1'b0, written[INDEX_BITS'(frame_read_slot)]})
                frame_fault = NETTSEND_READ_BOUNDS;
        end
    end

    // Both requesters share the bank read port. The selected response holds the
    // bank output until consumption, and contention alternates at acceptance.
    assign frame_write_conflict = write_valid && write_ready && !write_error && write_slot == frame_read_slot;
    assign pkt_req_ready = !rst && !rsp_pending && !frame_pending &&
                           (!frame_read_valid || frame_write_conflict || !favor_frame);
    assign frame_read_ready = !rst && !rsp_pending && !frame_pending &&
                              (!pkt_req_valid || favor_frame) && !frame_write_conflict;
    assign req_accept = pkt_req_valid && pkt_req_ready;
    assign frame_accept = frame_read_valid && frame_read_ready;
    assign memory_read = (req_accept && req_fault == NETTSEND_READ_OK) ||
                         (frame_accept && frame_fault == NETTSEND_READ_OK);
    assign pkt_rsp_valid = !rst && rsp_pending;
    assign pkt_rsp = '{context_generation: rsp_generation,
                       data: rsp_fault == NETTSEND_READ_OK ? read_data : 32'd0,
                       fault: rsp_fault};
    assign frame_rsp_valid = !rst && frame_pending;
    assign frame_rsp_fault = saved_frame_fault;
    assign frame_rsp_data = saved_frame_fault == NETTSEND_READ_OK ? read_data : 32'd0;
    assign release_stale = !rst && pkt_release_valid &&
                           (pkt_release.context_generation != context_generation ||
                            (pkt_context.valid && !possession_ok));
    // Reads win when a request and a release arrive concurrently. Keep the
    // reference until any held response has been consumed.
    assign pkt_release_ready = !rst && !rsp_pending && !pkt_req_valid && !release_stale &&
                               (!pkt_context.valid || !(&context_generation));
    assign release_accept = pkt_release_valid && pkt_release_ready;
    assign pop = release_accept && pkt_context.valid;

    always_ff @(posedge clk) begin
        if (rst) begin
            rsp_pending <= 0;
            rsp_generation <= 0;
            rsp_fault <= NETTSEND_READ_OK;
            frame_pending <= 0;
            saved_frame_fault <= NETTSEND_READ_OK;
            favor_frame <= 0;
            context_generation <= CONTEXT_GENERATION_RESET;
            context_exhausted <= 0;
            reserved_slot <= 0;
            reserved_generation <= 0;
            sealed_length <= 0;
        end else begin
            if (seal) begin
                reserved_slot <= group_slot;
                reserved_generation <= group_generation;
                sealed_length <= written[INDEX_BITS'(group_slot)];
            end
            if (pkt_rsp_valid && pkt_rsp_ready)
                rsp_pending <= 0;
            if (req_accept) begin
                rsp_pending <= 1;
                rsp_generation <= pkt_req.context_generation;
                rsp_fault <= req_fault;
                favor_frame <= 1;
            end
            if (frame_rsp_valid && frame_rsp_ready)
                frame_pending <= 0;
            if (frame_accept) begin
                frame_pending <= 1;
                saved_frame_fault <= frame_fault;
                favor_frame <= 0;
            end
            if (pop || (publish && group_count != 0 && occupancy == 0))
                context_generation <= context_generation + 64'd1;
            if ((&context_generation) &&
                ((pkt_release_valid && pkt_context.valid) ||
                 (commit_valid && group_complete && group_count != 0 && occupancy == 0)))
                context_exhausted <= 1;
        end
    end

    slot_allocator #(.SLOT_COUNT(SLOT_COUNT), .GENERATION_RESET(SLOT_GENERATION_RESET)) slots (
        .clk(clk), .rst(rst), .allocate_valid(alloc_valid), .allocate_ready(alloc_ready),
        .allocate_slot(alloc_slot), .allocate_generation(alloc_generation),
        .generation_exhausted(slot_exhausted), .accepted_write(write_valid && write_ready && !write_error),
        .write_slot(write_slot), .write_size(write_size), .seal(seal), .seal_slot(group_slot),
        .publish(publish), .abort_stage(abort_stage), .stage_slot(reserved_slot),
        .publish_count(group_count), .discard(discard), .discard_slot(discard_slot),
        .release_ref(pop), .release_slot(head_descriptor.slot), .filling(filling),
        .generations(generations), .written(written), .references(references)
    );
    descriptor_queue #(.DEPTH(DESC_DEPTH)) descriptors (
        .clk(clk), .rst(rst), .begin_group(seal), .requested_count(group_size), .can_reserve(can_reserve),
        .staging(staging), .group_count(group_count), .stage_space(stage_space),
        .stage_push(desc_valid && desc_ready && !desc_error), .stage_descriptor(descriptor),
        .group_complete(group_complete), .commit_group(publish), .abort_group(abort_stage),
        .pop(pop), .occupancy(occupancy), .head_descriptor(head_descriptor)
    );
    packet_store #(.SLOT_COUNT(SLOT_COUNT), .SLOT_BYTES(SLOT_BYTES), .WRITE_BYTES(WRITE_BYTES)) store (
        .clk(clk), .write_enable(write_valid && write_ready && !write_error), .write_slot(write_slot),
        .write_offset(write_offset), .write_data(write_data), .write_keep(write_keep),
        .read_enable(memory_read), .read_slot(frame_accept ? frame_read_slot : head_descriptor.slot),
        .read_offset(frame_accept ? frame_read_offset : head_descriptor.message_offset + pkt_req.offset[15:0]),
        .read_width(frame_accept ? frame_read_width : pkt_req.width),
        .read_data(read_data)
    );

`ifndef SYNTHESIS
    initial begin
        assert (SLOT_COUNT >= 1 && SLOT_COUNT <= 256 && WRITE_BYTES >= 4 && WRITE_BYTES <= 64 &&
                (WRITE_BYTES & (WRITE_BYTES - 1)) == 0 && SLOT_BYTES >= WRITE_BYTES &&
                SLOT_BYTES <= 65532 && SLOT_BYTES % WRITE_BYTES == 0 && DESC_DEPTH >= 1 && DESC_DEPTH <= 65535)
            else $fatal(1, "invalid packet ownership dimensions");
    end
    assert property (@(posedge clk) disable iff (rst)
        pkt_rsp_valid && !pkt_rsp_ready |=> pkt_rsp_valid && $stable(pkt_rsp))
        else $fatal(1, "packet response changed before capture");
    assert property (@(posedge clk) disable iff (rst)
        frame_rsp_valid && !frame_rsp_ready |=> frame_rsp_valid && $stable({frame_rsp_fault, frame_rsp_data}))
        else $fatal(1, "private frame response changed before capture");
    assert property (@(posedge clk) disable iff (rst) !(req_accept && frame_accept))
        else $fatal(1, "two readers accepted by one packet store port");
    assert property (@(posedge clk) disable iff (rst)
        pkt_context.valid && !pop |=> $stable(pkt_context))
        else $fatal(1, "descriptor changed without releasing the head");
    assert property (@(posedge clk) disable iff (rst)
        pkt_context.valid |-> possession_ok)
        else $fatal(1, "published descriptor does not own a live slot");
    assert property (@(posedge clk) disable iff (rst)
        req_accept && req_fault == NETTSEND_READ_OK && write_valid && write_ready && !write_error
            |-> head_descriptor.slot != write_slot)
        else $fatal(1, "simultaneous receive/CPU access to the same slot");
`endif
endmodule
