// Owns slot identity, initialized-byte counts and descriptor references.
module slot_allocator #(
    parameter int SLOT_COUNT = 4,
    parameter logic [63:0] GENERATION_RESET = 64'd0
) (
    input logic clk, rst,
    input logic allocate_valid,
    output logic allocate_ready,
    output logic [7:0] allocate_slot,
    output logic [63:0] allocate_generation,
    output logic generation_exhausted,
    input logic accepted_write,
    input logic [7:0] write_slot,
    input logic [15:0] write_size,
    input logic seal, publish, abort_stage,
    input logic [7:0] seal_slot, stage_slot,
    input logic [15:0] publish_count,
    input logic discard,
    input logic [7:0] discard_slot,
    input logic release_ref,
    input logic [7:0] release_slot,
    output logic [SLOT_COUNT-1:0] filling,
    output logic [63:0] generations [SLOT_COUNT],
    output logic [15:0] written [SLOT_COUNT],
    output logic [15:0] references [SLOT_COUNT]
);
    localparam int INDEX_BITS = SLOT_COUNT <= 1 ? 1 : $clog2(SLOT_COUNT);
    logic [SLOT_COUNT-1:0] allocated;
    logic free_exists;

    always_comb begin
        allocate_ready = 0;
        allocate_slot = 0;
        allocate_generation = 0;
        free_exists = 0;
        for (int slot = 0; slot < SLOT_COUNT; slot++) begin
            if (!allocated[slot]) begin
                free_exists = 1;
                if (!rst && !allocate_ready && !(&generations[slot])) begin
                    allocate_ready = 1;
                    allocate_slot = 8'(slot);
                    allocate_generation = generations[slot] + 64'd1;
                end
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            allocated <= '0;
            filling <= '0;
            generation_exhausted <= 0;
            for (int slot = 0; slot < SLOT_COUNT; slot++) begin
                generations[slot] <= GENERATION_RESET;
                written[slot] <= 0;
                references[slot] <= 0;
            end
        end else begin
            if (allocate_valid && free_exists && !allocate_ready)
                generation_exhausted <= 1;
            if (allocate_valid && allocate_ready) begin
                allocated[INDEX_BITS'(allocate_slot)] <= 1;
                filling[INDEX_BITS'(allocate_slot)] <= 1;
                generations[INDEX_BITS'(allocate_slot)] <= allocate_generation;
                written[INDEX_BITS'(allocate_slot)] <= 0;
            end
            if (accepted_write) begin
                if (allocate_valid && allocate_ready && allocate_slot == write_slot)
                    written[INDEX_BITS'(write_slot)] <= write_size;
                else
                    written[INDEX_BITS'(write_slot)] <= written[INDEX_BITS'(write_slot)] + write_size;
            end
            if (seal)
                filling[INDEX_BITS'(seal_slot)] <= 0;
            if (discard) begin
                allocated[INDEX_BITS'(discard_slot)] <= 0;
                filling[INDEX_BITS'(discard_slot)] <= 0;
            end
            if (publish) begin
                references[INDEX_BITS'(stage_slot)] <= publish_count;
                if (publish_count == 0)
                    allocated[INDEX_BITS'(stage_slot)] <= 0;
            end
            if (abort_stage)
                allocated[INDEX_BITS'(stage_slot)] <= 0;
            if (release_ref) begin
                references[INDEX_BITS'(release_slot)] <= references[INDEX_BITS'(release_slot)] - 16'd1;
                if (references[INDEX_BITS'(release_slot)] == 1)
                    allocated[INDEX_BITS'(release_slot)] <= 0;
            end
        end
    end

`ifndef SYNTHESIS
    assert property (@(posedge clk) disable iff (rst)
        release_ref |-> allocated[INDEX_BITS'(release_slot)] && !filling[INDEX_BITS'(release_slot)] && references[INDEX_BITS'(release_slot)] != 0)
        else $fatal(1, "slot reference underflow or double release");
    assert property (@(posedge clk) disable iff (rst)
        (publish || abort_stage) |-> allocated[INDEX_BITS'(stage_slot)] && !filling[INDEX_BITS'(stage_slot)] && references[INDEX_BITS'(stage_slot)] == 0)
        else $fatal(1, "staged frame lost its reservation");
    assert property (@(posedge clk) disable iff (rst)
        accepted_write |-> ((allocate_valid && allocate_ready && allocate_slot == write_slot) ||
                            (allocated[INDEX_BITS'(write_slot)] && filling[INDEX_BITS'(write_slot)] &&
                             references[INDEX_BITS'(write_slot)] == 0)))
        else $fatal(1, "write to a published or free slot");
`endif
endmodule
