// Staging writes use the unpublished ring tail. A commit exposes the group in
// one update to the visible count and tail.
module descriptor_queue
import nettsend_v1_pkg::*;
#(
    parameter int DEPTH = 16
) (
    input logic clk, rst,
    input logic begin_group,
    input logic [15:0] requested_count,
    output logic can_reserve,
    output logic staging,
    output logic [15:0] group_count,
    output logic stage_space,
    input logic stage_push,
    input message_descriptor_t stage_descriptor,
    output logic group_complete,
    input logic commit_group, abort_group,
    input logic pop,
    output logic [15:0] occupancy,
    output message_descriptor_t head_descriptor
);
    localparam int INDEX_BITS = DEPTH <= 1 ? 1 : $clog2(DEPTH);
    message_descriptor_t entries [0:DEPTH-1];
    logic [INDEX_BITS-1:0] head, tail;
    logic [15:0] staged_count;

    function automatic logic [INDEX_BITS-1:0] advance(
        input logic [INDEX_BITS-1:0] pointer, input logic [15:0] count
    );
        int result;
        result = int'(pointer) + int'(count);
        return INDEX_BITS'(result >= DEPTH ? result - DEPTH : result);
    endfunction

    assign can_reserve = !staging && int'(occupancy) + int'(requested_count) <= DEPTH;
    assign stage_space = staging && staged_count < group_count;
    assign group_complete = staging && staged_count == group_count;
    assign head_descriptor = occupancy != 0 ? entries[head] : '0;

    always_ff @(posedge clk) begin
        if (rst) begin
            head <= 0;
            tail <= 0;
            occupancy <= 0;
            staging <= 0;
            group_count <= 0;
            staged_count <= 0;
        end else begin
            if (begin_group) begin
                staging <= 1;
                group_count <= requested_count;
                staged_count <= 0;
            end
            if (stage_push) begin
                entries[advance(tail, staged_count)] <= stage_descriptor;
                staged_count <= staged_count + 16'd1;
            end
            if (commit_group || abort_group)
                staging <= 0;
            if (commit_group)
                tail <= advance(tail, group_count);
            if (pop)
                head <= advance(head, 16'd1);
            if (commit_group || pop)
                occupancy <= occupancy + (commit_group ? group_count : 16'd0) - {15'd0, pop};
        end
    end

`ifndef SYNTHESIS
    assert property (@(posedge clk) disable iff (rst) pop |-> occupancy != 0)
        else $fatal(1, "descriptor queue underflow");
    assert property (@(posedge clk) disable iff (rst) commit_group |-> group_complete)
        else $fatal(1, "partial descriptor group published");
    assert property (@(posedge clk) disable iff (rst)
        int'(occupancy) + (staging ? int'(group_count) : 0) <= DEPTH)
        else $fatal(1, "descriptor reservation exceeded queue capacity");
`endif
endmodule
