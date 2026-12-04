// Use one bank per write lane. A contiguous CPU field touches each bank at most once.
module packet_store #(
    parameter int SLOT_COUNT = 4,
    parameter int SLOT_BYTES = 2048,
    parameter int WRITE_BYTES = 4
) (
    input logic clk,
    input logic write_enable,
    input logic [7:0] write_slot,
    input logic [15:0] write_offset,
    input logic [8*WRITE_BYTES-1:0] write_data,
    input logic [WRITE_BYTES-1:0] write_keep,
    input logic read_enable,
    input logic [7:0] read_slot,
    input logic [15:0] read_offset,
    input logic [2:0] read_width,
    output logic [31:0] read_data
);
    localparam int BANK_BITS = $clog2(WRITE_BYTES);
    localparam int WORDS_PER_SLOT = SLOT_BYTES / WRITE_BYTES;
    localparam int WORDS_PER_BANK = SLOT_COUNT * WORDS_PER_SLOT;
    localparam int ADDR_BITS = WORDS_PER_BANK <= 1 ? 1 : $clog2(WORDS_PER_BANK);
    logic [7:0] bank_data [WRITE_BYTES];
    logic [BANK_BITS-1:0] first_bank;
    logic [2:0] width_q;

    for (genvar bank = 0; bank < WRITE_BYTES; bank++) begin : gen_bank
        logic [7:0] memory [0:WORDS_PER_BANK-1];
        logic [BANK_BITS-1:0] lane;
        logic [16:0] byte_address;
        logic [ADDR_BITS-1:0] write_index, read_index;

        assign lane = BANK_BITS'(bank) - read_offset[BANK_BITS-1:0];
        assign write_index = ADDR_BITS'(int'(write_slot) * WORDS_PER_SLOT + int'(write_offset[15:BANK_BITS]));
        assign byte_address = {1'b0, read_offset} + 17'(lane);
        assign read_index = ADDR_BITS'(int'(read_slot) * WORDS_PER_SLOT + int'(byte_address[16:BANK_BITS]));
        always_ff @(posedge clk) begin
            if (write_enable && write_keep[bank])
                memory[write_index] <= write_data[8*bank +: 8];
            if (read_enable && int'(lane) < int'(read_width))
                bank_data[bank] <= memory[read_index];
        end
    end

    always_ff @(posedge clk) begin
        if (read_enable) begin
            first_bank <= read_offset[BANK_BITS-1:0];
            width_q <= read_width;
        end
    end

    always_comb begin
        read_data = 0;
        for (int b = 0; b < 4; b++)
            if (b < int'(width_q))
                read_data = (read_data << 8) | {24'd0, bank_data[BANK_BITS'(first_bank + BANK_BITS'(b))]};
    end
endmodule
