// Four byte banks allow a contiguous unaligned field to touch each bank once.
module packet_store #(
    parameter int SLOT_COUNT = 4,
    parameter int SLOT_BYTES = 2048
) (
    input logic clk,
    input logic write_enable,
    input logic [7:0] write_slot,
    input logic [15:0] write_offset,
    input logic [31:0] write_data,
    input logic [3:0] write_keep,
    input logic read_enable,
    input logic [7:0] read_slot,
    input logic [15:0] read_offset,
    input logic [2:0] read_width,
    output logic [31:0] read_data
);
    localparam int WORDS_PER_SLOT = SLOT_BYTES / 4;
    localparam int WORDS_PER_BANK = SLOT_COUNT * WORDS_PER_SLOT;
    localparam int ADDR_BITS = WORDS_PER_BANK <= 1 ? 1 : $clog2(WORDS_PER_BANK);
    logic [7:0] bank_data [4];
    logic [1:0] first_bank;
    logic [2:0] width_q;

    for (genvar bank = 0; bank < 4; bank++) begin : gen_bank
        logic [7:0] memory [0:WORDS_PER_BANK-1];
        logic [1:0] lane;
        logic [16:0] byte_address;
        logic [ADDR_BITS-1:0] write_index, read_index;

        assign lane = 2'(bank) - read_offset[1:0];
        assign write_index = ADDR_BITS'(int'(write_slot) * WORDS_PER_SLOT + int'(write_offset[15:2]));
        assign byte_address = {1'b0, read_offset} + {15'd0, lane};
        assign read_index = ADDR_BITS'(int'(read_slot) * WORDS_PER_SLOT + int'(byte_address[16:2]));
        always_ff @(posedge clk) begin
            if (write_enable && write_keep[bank])
                memory[write_index] <= write_data[8*bank +: 8];
            if (read_enable && {1'b0, lane} < read_width)
                bank_data[bank] <= memory[read_index];
        end
    end

    always_ff @(posedge clk) begin
        if (read_enable) begin
            first_bank <= read_offset[1:0];
            width_q <= read_width;
        end
    end

    always_comb begin
        read_data = 0;
        for (int b = 0; b < 4; b++)
            if (b < int'(width_q))
                read_data = (read_data << 8) | {24'd0, bank_data[2'(first_bank + 2'(b))]};
    end
endmodule
