/*
    READ ONLY DIRECT MAPPED CACHE
    USE FOR I-CACHE

    FEATURES:
    - Prefetches next n-lines
    - On a hard miss, resets the prefetch address
    - Otherwise, if the line is already in cache we continue prefetching
    - Utilizes non-blocking dram interface

    Example: 
        add1 -> pfetch hit
        call -> if the entire function is in the cache, we wont hard miss
        add2 -> since we didn't hard miss, this is prefetched

    INTERFACE NOTES:
    - INPUTS MUST BE HELD UNTIL RESP IS HIGH

    POTENTIAL IMPROVEMENTS:
    - VICTIM CACHE
*/

module cache_ro_dm_prf_nb
import rv32im_types::*;
import cache_types::*;
import params::*;
#(
    parameter LINE_SIZE = 256,
    parameter UFP_LINE_SIZE = 32*FRONTEND_WIDTH,
    parameter SET_NUM_LOG2 = ICACHE_SET_NUM_LOG2,
    parameter PFETCH_NUM_LOG2 = 2
)(
    input   logic           clk,
    input   logic           rst,

    input   logic   [31:0]                  ufp_addr,
    input   logic                           ufp_read,
    output  logic   [UFP_LINE_SIZE-1:0]     ufp_rdata,
    output  logic                           ufp_resp,

    // memory side signals, dfp -> downward facing port
    output  logic   [31:0]          dfp_addr,
    output  logic                   dfp_read,
    input   logic                   dfp_acc,
    input   logic   [LINE_SIZE-1:0] dfp_rdata,
    input   logic                   dfp_resp,
    input   logic   [31:0]          dfp_raddr

); 
    //Local Parameters
    localparam RMASK_WIDTH = UFP_LINE_SIZE / 8;
    localparam WMASK_WIDTH = LINE_SIZE / 8;
    localparam SET_NUM = 1 << SET_NUM_LOG2;

    localparam OFFSET_HIGH = $clog2(LINE_SIZE/8) - 1;       // clog2(256/8)-1 = clog2(32)-1 = 5-1 = 4
    localparam OFFSET_LOW  = 0;                             // always 0, byte offset starts at bit 0
    localparam INDEX_HIGH  = OFFSET_HIGH + SET_NUM_LOG2;    // 4 + 4 = 8
    localparam INDEX_LOW   = OFFSET_HIGH + 1;               // 4 + 1 = 5
    localparam TAG_HIGH    = 31;                            // always 31 for 32-bit address
    localparam TAG_LOW     = INDEX_HIGH + 1;                // 8 + 1 = 9
    localparam TAG_WIDTH   = TAG_HIGH - TAG_LOW + 1;          

    localparam unsigned PFETCH_NUM = 1 << PFETCH_NUM_LOG2;

    //Registered Inputs
    logic   rst_prev;
    logic   [31:0]  ufp_addr_d;
    
    //SRAM Ports
    logic csb;
    logic [SET_NUM_LOG2-1:0] addr;
    logic data_web;
    logic [LINE_SIZE-1:0] data_din;
    logic [LINE_SIZE-1:0] data_dout;
    logic tag_web;
    logic [TAG_WIDTH-1:0] tag_din;
    logic [TAG_WIDTH-1:0] tag_dout;
    logic valid_web;
    logic valid_in;
    logic valid_out;

    /*
        PREFETCHING SCHEME
        BUFFER ADDRESS N = DATA AT LAST REQUEST ADDRESS + N
        ON PREFETCH HIT: DATA IS POPULATED TO THE SRAM
        ON PREFETCH MISS: RESET PREFETCH BUFFER
    */
    logic [31:0] pfetch_addr [PFETCH_NUM];
    logic [31:0] pfetch_addr_next [PFETCH_NUM];
    logic [LINE_SIZE-1:0] pfetch_data[PFETCH_NUM];          //Store prefetched data here
    logic pfetch_valid[PFETCH_NUM];
    logic pfetch_valid_next[PFETCH_NUM];
    logic [TAG_HIGH-INDEX_LOW:0] pfetch_tail_addr;                      //We need this to check prefetch hit
    logic [PFETCH_NUM_LOG2:0] pfetch_head, pfetch_head_next;     //Use to keep track of valid prefetch data
    logic [PFETCH_NUM_LOG2:0] pfetch_tail, pfetch_tail_next;
    logic [TAG_HIGH-INDEX_LOW:0] pfetch_hit_index_next;                  //Which prefetched line should we check
    logic [TAG_HIGH-INDEX_LOW:0] pfetch_hit_index;                  //Which prefetched line should we check
    logic [PFETCH_NUM_LOG2:0] pfetch_count;                      //Which prefetched line should we allocate
    logic pfetch_full;
    logic pfetch_web_prev;
    logic pfetch_csb_prev;

    logic hit;
    logic pfetch_hit, pfetch_hit_next;

    //Split into 2 state machines
    //Backend interacts with DRAM, Frontend interacts with CPU
    enum integer unsigned {
        f_idle,                 //No requests
        f_tag,                  //Check for hit in both prefetcher buffer and cache
        f_wait                  //Waiting for backend to respond on miss
    } f_state, f_state_next;

    enum integer unsigned {
        b_idle,                 //No requests and prefetcher buffer is full
        b_prefetch,              //Prefetching next n lines...
        b_alloc,                //Serving non-prefetched request (branch...)
        b_recheck               //We should check the next request first, to see if we need to prefetch
    } b_state, b_state_next, b_state_prev;

    always_ff @(posedge clk) begin
        rst_prev <= rst;

        if (rst) begin
            f_state <= f_idle;
            b_state <= b_prefetch;
            b_state_prev <= b_prefetch;
            for (integer unsigned i = 0; i < PFETCH_NUM; i++) begin
                pfetch_addr [i] <= 32'haaaaa000;
                pfetch_data [i] <= '0;
                pfetch_valid[i] <= '0;
            end
            ufp_addr_d <= 32'haaaaa000;
            pfetch_head <= '0;
            pfetch_tail <= '0;
            pfetch_tail_addr <= 27'(32'haaaaa000 >> 5);
            pfetch_web_prev <= '0;
            pfetch_hit <= '0;
        end else begin
            f_state <= f_state_next;
            b_state <= b_state_next;
            b_state_prev <= b_state;

            //Data only ever changes if we read from backend
            if (dfp_resp) begin
                for (integer unsigned i = 0; i < PFETCH_NUM; i++) begin
                    if (pfetch_addr[i] == dfp_raddr) begin
                        pfetch_data[i] <= dfp_rdata;
                    end
                end
            end

            //Address and Validity can change anytime
            for (integer unsigned i = 0; i < PFETCH_NUM; i++) begin
                pfetch_valid[i] <= pfetch_valid_next[i];
                pfetch_addr[i] <= pfetch_addr_next[i];
            end

            //Make sure that head, tail and prefetch_base address (tail address) is synchronized to backend

            //Head should increment if the current request has been accepted
            //Or if there is no request and we want to request a new one
            if (dfp_acc | (b_state != b_prefetch & b_state_next == b_prefetch) | b_state_next == b_alloc) begin
                pfetch_head <= pfetch_head_next;
            end

            //Tail should increment if we have responded, and the next request is a prefetch hit
            if ((pfetch_hit_next & ufp_read) | b_state_next == b_alloc) begin
                pfetch_tail <= pfetch_tail_next;
                pfetch_tail_addr <= ufp_addr[TAG_HIGH:INDEX_LOW];
            end

            pfetch_web_prev <= data_web;
            pfetch_csb_prev <= csb;

            //Always assign hit and inflight on read request,
            //On miss: If the next miss is a prefetch, then we will log it
            if (ufp_read | (b_state == b_alloc) & dfp_acc) begin
                pfetch_hit <= pfetch_hit_next;
            end
            
            unique case (f_state)
                f_idle: begin
                    if (ufp_read) begin
                        ufp_addr_d  <= ufp_addr;
                    end
                end
                f_tag: begin
                    if (ufp_resp & ufp_read) begin
                        ufp_addr_d  <= ufp_addr;
                    end
                end
                default: begin end
            endcase
        end
    end

    assign pfetch_hit_index_next = ufp_addr[TAG_HIGH:INDEX_LOW] - pfetch_tail_addr;
    assign pfetch_hit_index = ufp_addr_d[TAG_HIGH:INDEX_LOW] - pfetch_tail_addr;

    logic [PFETCH_NUM_LOG2-1:0] pfetch_real_index;
    assign pfetch_real_index = pfetch_tail[PFETCH_NUM_LOG2-1:0] + pfetch_hit_index[PFETCH_NUM_LOG2-1:0];
    assign ufp_rdata = pfetch_hit & (pfetch_valid[pfetch_real_index[PFETCH_NUM_LOG2-1:0]]) ? pfetch_data[pfetch_real_index[PFETCH_NUM_LOG2-1:0]][32*ufp_addr_d[OFFSET_HIGH:2] +: UFP_LINE_SIZE] : 
                        (hit ? data_dout[32*ufp_addr_d[OFFSET_HIGH:2] +: UFP_LINE_SIZE] : pfetch_data[pfetch_real_index[PFETCH_NUM_LOG2-1:0]][32*ufp_addr_d[OFFSET_HIGH:2] +: UFP_LINE_SIZE]);
    assign pfetch_count = pfetch_head - pfetch_tail;                                            //Technically is off by 1, but we account for this below
    assign pfetch_full = pfetch_count >= (PFETCH_NUM_LOG2+1)'(PFETCH_NUM - 1);    
    assign pfetch_hit_next = pfetch_hit_index_next <= (TAG_HIGH-OFFSET_HIGH)'(pfetch_count) & ufp_addr[TAG_HIGH:INDEX_LOW] >= pfetch_tail_addr;

    always_comb begin
        ufp_resp = '0;
        dfp_addr = '0;
        dfp_read = '0;

        csb = '0;
        addr = '0;
        data_web = '0;
        data_din = '0;
        tag_web = '0;
        tag_din = '0;
        valid_web = '0;
        valid_in = '0;

        for (integer unsigned i = 0; i < PFETCH_NUM; i++) begin
            pfetch_addr_next[i] = pfetch_addr[i];
            pfetch_valid_next[i] = pfetch_valid[i];
        end

        pfetch_head_next = pfetch_head;
        pfetch_tail_next = pfetch_tail;

        hit = '0;

        f_state_next = f_state;
        b_state_next = b_state;

        unique case (f_state)
            f_idle: begin
                csb = (ufp_read != '0);
                addr = ufp_addr[INDEX_HIGH:INDEX_LOW];

                f_state_next = csb ? f_tag : f_idle;
            end
            f_tag: begin
                addr = ufp_addr[INDEX_HIGH:INDEX_LOW];
                tag_din = ufp_addr_d[TAG_HIGH:TAG_LOW];

                hit = (tag_dout == tag_din) & !pfetch_web_prev & pfetch_csb_prev & valid_out;

                //Prioritize pfetch if it is already valid
                //Then, check if we hit in the cache
                //Lastly, we wait for the valid if we also missed in the cache
                if (pfetch_hit & pfetch_valid[pfetch_real_index[PFETCH_NUM_LOG2-1:0]]) begin
                    csb = (ufp_read != '0);
                    ufp_resp = '1;

                    f_state_next = csb ? f_tag : f_idle;
                end else if (hit) begin
                    csb = (ufp_read != '0);
                    ufp_resp = '1;
                    
                    f_state_next = csb ? f_tag : f_idle;
                end else if (pfetch_hit) begin
                    if (pfetch_valid[pfetch_real_index[PFETCH_NUM_LOG2-1:0]]) begin
                        csb = (ufp_read != '0);
                        ufp_resp = '1;

                        f_state_next = csb ? f_tag : f_idle;
                    end
                end else if (!pfetch_web_prev) begin
                    //On a miss we wait until the backend fulfills request
                    //This transition only happens on a hard miss : non-prefetched i.e branches
                    f_state_next = f_wait;
                end

                //If SRAM Wrote back in the last cycle:
                //The next data is not prefetched, then we need to actually check for a hit
                if (pfetch_web_prev & !pfetch_hit) begin
                    csb = '1;
                    addr = ufp_addr_d[INDEX_HIGH:INDEX_LOW];
                end

                //SRAM writeback logic
                //Write prefetched line to SRAM if there is no request, or the next request is prefetched
                if ((!ufp_read | pfetch_hit_next) & ufp_resp & pfetch_hit & !hit) begin
                    csb = '1;
                    addr = ufp_addr_d[INDEX_HIGH:INDEX_LOW];
                    data_web = '1;
                    data_din = pfetch_data[pfetch_real_index[PFETCH_NUM_LOG2-1:0]];
                    tag_web = '1;
                    tag_din = ufp_addr_d[TAG_HIGH:TAG_LOW];
                    valid_web = '1;
                    valid_in = '1;    
                end

            end
            f_wait: begin
                //Wait until backend sends the request
                //After alloc fills it in, the first prefetched line will be waiting...
                //Then go back to tag to wait for valid and guarantee a prefetch hit
                if ((b_state == b_alloc) & dfp_acc) begin
                    f_state_next = f_tag;
                end
            end
            default: begin
                f_state_next = f_idle;
            end
        endcase

        unique case (b_state) 
            b_idle: begin
                if (f_state == f_wait) begin
                    b_state_next = b_alloc;             //If we got a hard miss allocate that block
                end else if (!pfetch_full) begin
                    b_state_next = b_prefetch;          //If no hard miss, we try to prefetch if prefetcher's not full
                end
            end
            b_prefetch: begin
                //Prefetch the next line
                dfp_addr = {(pfetch_tail_addr + (TAG_HIGH-OFFSET_HIGH)'(pfetch_count)), {(OFFSET_HIGH+1){1'b0}}};
                if (dfp_acc) begin
                    dfp_addr = {(pfetch_tail_addr + (TAG_HIGH-OFFSET_HIGH)'(pfetch_count + 1'b1)), {(OFFSET_HIGH+1){1'b0}}};
                end
                dfp_read = !rst & !rst_prev & (!pfetch_full | b_state_prev == b_idle);

                //Only transition states if the current request has been processed
                if (dfp_acc) begin
                    if (f_state == f_wait) begin
                        b_state_next = b_alloc; 
                    end else if (!pfetch_hit_next & ufp_read) begin
                        b_state_next = b_recheck;
                    end else if (!pfetch_full) begin
                        b_state_next = b_prefetch;
                    end else begin
                        b_state_next = b_idle;
                    end
                end
            end
            b_alloc: begin
                //Prefetch the hard miss line
                dfp_addr = {ufp_addr_d[TAG_HIGH:INDEX_LOW], {(OFFSET_HIGH+1){1'b0}}};
                dfp_read = !dfp_acc & (b_state_prev == b_alloc);

                if (dfp_acc & (b_state_prev == b_alloc)) begin
                    b_state_next = b_prefetch;
                end
            end
            b_recheck: begin
                if (ufp_read) begin
                    b_state_next = b_recheck;
                end else if (!pfetch_hit & !hit) begin
                    b_state_next = b_alloc;
                end else if (!pfetch_full) begin
                    b_state_next = b_prefetch;
                end else begin
                    b_state_next = b_idle;
                end
            end
            default: begin
                b_state_next = b_idle;
            end
        endcase

        //Address matching
        if (dfp_resp) begin
            for (integer unsigned i = 0; i < PFETCH_NUM; i++) begin
                if (pfetch_addr[i] == dfp_raddr) begin
                    pfetch_valid_next[i] = '1;
                end
            end
        end

        //Need to put assignments here due to conflicts with 2 unique blocks
        //Head only increments on accept or flush anyway, so we can set this here
        pfetch_head_next = pfetch_head;

        //Set validity and address if we are prefetching a new line
        if (b_state == b_alloc) begin
            pfetch_head_next = (PFETCH_NUM_LOG2+1)'(1'd1);
            pfetch_addr_next[1] = {(pfetch_tail_addr + (TAG_HIGH-OFFSET_HIGH)'(pfetch_count + 1'b1)), {(OFFSET_HIGH+1){1'b0}}};
        end else if (b_state == b_idle & !pfetch_full) begin
            pfetch_head_next = pfetch_head + 1'd1;
            pfetch_valid_next[pfetch_head_next[PFETCH_NUM_LOG2-1:0]] = '0;
            pfetch_addr_next[pfetch_head_next[PFETCH_NUM_LOG2-1:0]] = {(pfetch_tail_addr + (TAG_HIGH-OFFSET_HIGH)'(pfetch_count + 1'b1)), {(OFFSET_HIGH+1){1'b0}}};
        end else if (b_state == b_prefetch) begin
            if (!pfetch_full & f_state != f_wait & dfp_acc) begin
                pfetch_head_next = pfetch_head + 1'd1;
                pfetch_addr_next[pfetch_head_next[PFETCH_NUM_LOG2-1:0]] = {(pfetch_tail_addr + (TAG_HIGH-OFFSET_HIGH)'(pfetch_count + 1'b1)), {(OFFSET_HIGH+1){1'b0}}};
                pfetch_valid_next[pfetch_head_next[PFETCH_NUM_LOG2-1:0]] = '0;
            end
        end

        //Next tail should be whatever the hit line is
        pfetch_tail_next = pfetch_tail + pfetch_hit_index_next[PFETCH_NUM_LOG2:0];  
        
        //Always prioritize flush on a hard miss
        if (b_state_next == b_alloc) begin
            pfetch_head_next = '0;
            pfetch_tail_next = '0;
            pfetch_addr_next[0] = {ufp_addr_d[TAG_HIGH:INDEX_LOW], {(OFFSET_HIGH+1){1'b0}}};
            for (integer unsigned i = 0; i < PFETCH_NUM; i++) begin
                pfetch_valid_next[i] = '0;
            end
        end
    end

    cache_ro_dm_data_array data_array (
        .clk0       (clk),
        .csb0       (~csb),
        .web0       (~data_web),
        .addr0      (addr),
        .din0       (data_din),
        .dout0      (data_dout)
    );
    cache_ro_dm_tag_array tag_array (
        .clk0       (clk),
        .csb0       (~csb),
        .web0       (~tag_web),
        .addr0      (addr),
        .din0       (tag_din),
        .dout0      (tag_dout)
    );
    sp_ff_array #(
        .S_INDEX(SET_NUM_LOG2)
    ) valid_array (
        .clk0       (clk),
        .rst0       (rst),
        .csb0       (~csb),
        .web0       (~valid_web),
        .addr0      (addr),
        .din0       (valid_in),
        .dout0      (valid_out)
    );

    logic [31:0] pfetch_tail_addr_debug; 
    always_comb begin
        pfetch_tail_addr_debug = {pfetch_tail_addr, 5'b0};
    end

endmodule