// Blocking, single-port synchronous RAM. Consume the response on the next edge.
// A reset before that edge cancels a pending write and preserves RAM contents.
module tcm_bank #(
    parameter logic [31:0] BASE = 0,
    parameter int unsigned BYTES = 4096,
    parameter bit READ_ONLY = 0,
    parameter string INIT_FILE = ""
) (
    input  logic clk, rst,
    input  logic [31:0] addr,
    input  logic [3:0] rmask, wmask,
    input  logic [31:0] wdata,
    output logic [31:0] rdata,
    output logic resp, error
);
    localparam int INDEX_BITS = (BYTES > 4) ? $clog2(BYTES / 4) : 1;
    localparam logic [31:0] LAST_WORD_OFFSET = BYTES - 4;
    logic [31:0] words [0:BYTES/4-1];
    logic [31:0] offset, saved_wdata;
    logic [INDEX_BITS-1:0] index, saved_index, ram_index;
    logic [3:0] saved_wmask;
    logic response_pending, response_error, accept, legal, write_commit;

    initial if (INIT_FILE != "") $readmemh(INIT_FILE, words);

    assign offset = addr - BASE;
    assign index = offset[INDEX_BITS+1:2];
    assign legal = addr >= BASE && offset <= LAST_WORD_OFFSET && addr[1:0] == 0 &&
                   !((|rmask) && (|wmask)) && !(READ_ONLY && (|wmask));
    assign accept = !rst && !response_pending && ((|rmask) || (|wmask));
    assign resp = !rst && response_pending;
    assign error = resp && response_error;
    assign write_commit = !READ_ONLY && resp && !error && (|saved_wmask);
    assign ram_index = write_commit ? saved_index : index;

    always_ff @(posedge clk) begin
        if (rst) begin
            response_pending <= 0;
            response_error <= 0;
        end else begin
            response_pending <= accept;
            if (accept) begin
                response_error <= !legal;
                saved_index <= index;
                saved_wmask <= wmask;
                saved_wdata <= wdata;
            end
        end
    end

    // Keep RAM data and the synchronous read register outside the reset logic
    // so FPGA tools can infer byte-enabled memory.
    always_ff @(posedge clk) begin
        if (write_commit) begin
            for (int lane = 0; lane < 4; lane++)
                if (saved_wmask[lane])
                    words[ram_index][8*lane +: 8] <= saved_wdata[8*lane +: 8];
        end else if (accept && legal && (|rmask)) begin
            rdata <= words[ram_index];
        end
    end
endmodule
