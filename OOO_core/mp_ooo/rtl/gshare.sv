module gshare
import params::*;
import rv32im_types::*;
(
    input logic clk,
    input logic rst,

    //Signals from Fetch1
    input logic [31:0]                    if1_pc,
    input logic                           pred_req,
    input logic                           if1_stall,

    //Signals from Fetch2
    output logic [1:0]                    pht_counter,
    output logic [PHT_DEPTH_LOG2-1:0]     pht_index,

    //Checkpoint from Fetch2
    input logic [FRONTEND_WIDTH-1:0]      checkpoint,
    input logic [$clog2(BR_MASK_LEN):0]   checkpoint_addr [FRONTEND_WIDTH],

    //Flush from Branch CDB
    input logic                           flush,
    input logic                           broadcast_is_valid,
    input logic                           broadcast_is_br,
    input logic                           flush_result,
    input logic [PHT_DEPTH_LOG2-1:0]      flush_pht_index,
    input logic [1:0]                     flush_pht_counter,
    input logic [$clog2(BR_MASK_LEN):0]   flush_addr
);

    localparam FIFO_DATA_WIDTH = PHT_DEPTH_LOG2 + 2; // Index width + 2 bits for Prediction State

    logic                      gshare_port_sel;
    logic                      gshare_we;
    logic [PHT_DEPTH_LOG2-1:0] gshare_req_addr;
    logic [1:0]                gshare_rdata;
    logic [1:0]                gshare_wdata;

    // -------------------------------------------------------------------------
    // Reset-counter FSM (replaces valid_array)
    // -------------------------------------------------------------------------
    logic                      rst_busy;
    logic [PHT_DEPTH_LOG2:0]   rst_ctr; // one extra bit to detect completion

    always_ff @(posedge clk) begin
        if (rst) begin
            rst_busy <= 1'b1;
            rst_ctr  <= '0;
        end else if (rst_busy) begin
            if (rst_ctr[PHT_DEPTH_LOG2]) begin
                rst_busy <= 1'b0;
            end
            rst_ctr <= rst_ctr + 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // Fetch2 signals (latched from fetch1)
    // -------------------------------------------------------------------------
    logic f2_branch_req;

    always_ff @(posedge clk) begin
        if (rst | flush)
            f2_branch_req <= 1'b0;
        else if (!if1_stall)
            f2_branch_req <= pred_req & !rst_busy;
        // else: hold current value through the stall
    end

    // -------------------------------------------------------------------------
    // BHR + speculative update at fetch2
    // -------------------------------------------------------------------------
    logic [PHT_DEPTH_LOG2-1:0] bhr;
    logic [PHT_DEPTH_LOG2-1:0] bhr_next;
    logic [PHT_DEPTH_LOG2-1:0] bhr_checkpoint [BR_MASK_LEN];
    logic [PHT_DEPTH_LOG2-1:0] bhr_checkpoint_next [BR_MASK_LEN];
    logic [PHT_DEPTH_LOG2-1:0] pht_req_index;

    always_ff @(posedge clk) begin
        if (rst) begin
            bhr <= '0;
            for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
                bhr_checkpoint[i] <= '0;
            end
            pht_index <= '0;
        end else begin
            bhr <= bhr_next;
            for(integer unsigned j = 0; j < FRONTEND_WIDTH; j++)begin
                if(!if1_stall & checkpoint[j])begin     // bhr_checkpoint_next changes when Fetch1 is not stalling and if we are doing a checkpoint
                    for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
                        bhr_checkpoint[i] <= bhr_checkpoint_next[i];
                    end
                end
            end
            if (!if1_stall & pred_req) pht_index <= pht_req_index; // If we are not making an requeest, there is no need to latch the calculated pht_index
        end
    end

    always_comb begin
        for (integer unsigned i = 0; i < BR_MASK_LEN; i++) begin
            bhr_checkpoint_next[i] = bhr_checkpoint[i];
        end
        
        bhr_next = bhr;

        // Recovery on misprediction
        if (flush) begin
            bhr_next = bhr_checkpoint[flush_addr[$clog2(BR_MASK_LEN)-1:0]];
            if (broadcast_is_br)
                bhr_next = {bhr_next[PHT_DEPTH_LOG2-2:0], flush_result};
        end

        // Checkpoint captures PRE-shift BHR for the fetch2 branch
        for (integer unsigned i = 0; i < FRONTEND_WIDTH; i++) begin
            if (checkpoint[i] & !if1_stall) begin
                bhr_checkpoint_next[checkpoint_addr[i][$clog2(BR_MASK_LEN)-1:0]] = bhr_next;
            end
        end

        // Speculative shift for fetch2 branch (skip on flush cycle to avoid double-update)
        if (!flush && f2_branch_req && !if1_stall) begin
            bhr_next = {bhr_next[PHT_DEPTH_LOG2-2:0], pht_counter[1]};
        end

        pht_req_index = if1_pc[PHT_DEPTH_LOG2-1+2:2] ^ bhr_next;
    end

    // -------------------------------------------------------------------------
    // PHT data update
    // -------------------------------------------------------------------------
    logic [1:0] updated_counter;

    always_comb begin
        if (flush_result) begin
            updated_counter = (flush_pht_counter == 2'b11) ? 2'b11 : flush_pht_counter + 2'b01;
        end else begin
            updated_counter = (flush_pht_counter == 2'b00) ? 2'b00 : flush_pht_counter - 2'b01;
        end
    end

    // -------------------------------------------------------------------------
    // FIFO
    // -------------------------------------------------------------------------
    logic [FIFO_DATA_WIDTH-1:0] fifo_data_in;
    logic                       fifo_enq;
    logic                       fifo_deq;
    logic [FIFO_DATA_WIDTH-1:0] fifo_data_out;
    logic                       fifo_empty;

    always_comb begin
        fifo_enq = broadcast_is_br & broadcast_is_valid;
        fifo_data_in = {updated_counter, flush_pht_index}; 
    end

    // -------------------------------------------------------------------------
    // SRAM arbitration
    // -------------------------------------------------------------------------
    always_comb begin
        gshare_req_addr = '0;
        gshare_wdata    = '0;
        gshare_port_sel = '0;
        gshare_we       = '0;
        fifo_deq        = 1'b0;

        if (rst_busy) begin
            // Reset sweep: write default weakly-taken to every entry
            gshare_port_sel = 1'b1;
            gshare_we       = 1'b1;
            gshare_req_addr = rst_ctr[PHT_DEPTH_LOG2-1:0];
            gshare_wdata    = 2'b10;
        end else if (pred_req & !if1_stall) begin
            gshare_port_sel = 1'b1;
            gshare_req_addr = pht_req_index;
        end else if (!fifo_empty & !if1_stall) begin
            gshare_port_sel = 1'b1;
            gshare_we       = 1'b1;
            gshare_req_addr = fifo_data_out[PHT_DEPTH_LOG2-1:0];
            gshare_wdata    = fifo_data_out[PHT_DEPTH_LOG2+1:PHT_DEPTH_LOG2];
            fifo_deq        = 1'b1;
        end
    end

    // -------------------------------------------------------------------------
    // Prediction output
    // -------------------------------------------------------------------------
    always_comb begin
        // After reset init, every entry is valid — SRAM output is always trustworthy
        pht_counter = rst_busy ? 2'b10 : gshare_rdata;
    end

    // -------------------------------------------------------------------------
    // SRAM
    // -------------------------------------------------------------------------
    
    gshare_pht_data_array gshare_data_array (
        .clk0  (clk),
        .csb0  (!gshare_port_sel),
        .web0  (!gshare_we),
        .addr0 (gshare_req_addr),
        .din0  (gshare_wdata),
        .dout0 (gshare_rdata)
    );

    queue #(
        .DEPTH_LOG2(ROB_GSHARE_FIFO_DEPTH_LOG2),
        .DATA_WIDTH(FIFO_DATA_WIDTH) 
    ) write_queue (
        .clk(clk),
        .rst(rst),
        .data_in(fifo_data_in),
        .queue(fifo_enq),
        .deque(fifo_deq),
        .data_out(fifo_data_out),
        .empty(fifo_empty),
        .full()
    );

endmodule