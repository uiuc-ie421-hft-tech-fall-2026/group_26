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
    parameter PFETCH_NUM = ICACHE_PFETCH_NUM
)(
    input   logic           clk,
    input   logic           rst,

    input   logic   [31:0]                  ufp_addr,
    input   logic                           ufp_read,
    output  logic   [UFP_LINE_SIZE-1:0]     ufp_rdata,
    output  logic                           ufp_resp,
    output  logic                           ufp_busy,
    input   logic                           ufp_interrupt,

    // memory side signals, dfp -> downward facing port
    output  logic   [31:0]          dfp_addr,
    output  logic                   dfp_read,
    input   logic                   dfp_acc,
    input   logic   [LINE_SIZE-1:0] dfp_rdata,
    input   logic                   dfp_resp,
    input   logic   [31:0]          dfp_raddr,
    output  logic                   dfp_prio,

    //Signal from dcache
    input   logic                   dfp_dcache_match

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

    //Split into 2 state machines
    //Backend interacts with DRAM, Frontend interacts with CPU
    typedef enum logic [1:0] {
        f_idle,                 //No requests
        f_tag,                  //Check for hit in both prefetcher buffer and cache
        f_wait,                 //Waiting for backend to respond on miss
        f_recheck               //Go here once f_wait responded
    } f_state_t;

    f_state_t f_state, f_state_next;

    typedef enum logic [1:0] {
        b_idle,                 //No requests and prefetcher buffer is full
        b_check,
        b_prefetch,             //Prefetching next n lines...
        b_alloc                 //Serving non-prefetched request (branch...)
    } b_state_t;
    
    b_state_t b_state, b_state_next;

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
    logic valid_out;

    // Inflight Signals
    logic inflight_web;
    logic [SET_NUM_LOG2-1:0] inflight_waddr;  // indexed by pfetch_addr on acc, dfp_raddr on resp
    logic [SET_NUM_LOG2-1:0] inflight_raddr;                      // indexed by ufp_addr_d to check demand collision
    logic inflight_out;                        // result of demand check
    logic inflight_check;                      // enable port 1 read
    logic inflight_resp_web;
    logic [SET_NUM_LOG2-1:0] inflight_resp_addr;

    //Prefetch Checks
    logic pfetch_check;
    logic [SET_NUM_LOG2-1:0] pfetch_check_addr;
    logic [TAG_WIDTH-1:0] pfetch_tag_out;
    logic pfetch_valid_out;

    logic [31:0] pfetch_addr, pfetch_addr_next;
    logic [TAG_HIGH:INDEX_LOW] pfetch_count;
    logic [31:0] pfetch_addr_p1;
    logic pfetch_full;

    logic miss_inflight, miss_inflight_next;

    logic hit;

    assign pfetch_count = pfetch_addr[TAG_HIGH:INDEX_LOW] - ufp_addr_d[TAG_HIGH:INDEX_LOW];
    assign pfetch_addr_p1 = {(pfetch_addr[TAG_HIGH:INDEX_LOW] + (TAG_HIGH-OFFSET_HIGH)'(1'b1)), {(OFFSET_HIGH+1){1'b0}}};
    assign pfetch_full = (pfetch_count) >= (TAG_HIGH-OFFSET_HIGH)'(PFETCH_NUM);
    assign ufp_rdata = data_dout[32*ufp_addr_d[OFFSET_HIGH:2] +: UFP_LINE_SIZE];
    assign dfp_prio = (pfetch_count <= (TAG_HIGH-OFFSET_HIGH)'(ICACHE_PFETCH_PRIO)); 

    always_ff @(posedge clk) begin
        rst_prev <= rst;

        if (rst) begin
            f_state <= f_idle;
            b_state <= b_idle;
            miss_inflight <= '0;

            ufp_addr_d <= 32'haaaaa000;
            pfetch_addr <= 32'haaaaa000;
        end else begin
            f_state <= f_state_next;
            b_state <= b_state_next;
            miss_inflight <= miss_inflight_next;

            if (ufp_read) ufp_addr_d <= ufp_addr;
            pfetch_addr <= pfetch_addr_next;
        end
    end

    always_comb begin
        ufp_resp = '0;
        dfp_addr = '0;
        dfp_read = '0;

        csb = '0;
        addr = '0;
        data_web = '0;
        data_din = dfp_rdata;
        tag_web = '0;
        tag_din = dfp_raddr[TAG_HIGH:TAG_LOW];
        valid_web = '0;

        pfetch_addr_next = pfetch_addr;
        pfetch_check = '0;
        pfetch_check_addr = '0;

        miss_inflight_next = miss_inflight;

        hit = '0;

        f_state_next = f_state;
        b_state_next = b_state;

        // Port 0 write: set on prefetch dfp_acc, clear on dfp_resp
        inflight_web   = '0;
        inflight_waddr = '0;
        inflight_check = '0;
        inflight_raddr = '0;
        inflight_resp_addr = dfp_raddr[INDEX_HIGH:INDEX_LOW];
        inflight_resp_web = '0;

        case (f_state)
            f_idle: begin
                csb = (ufp_read != '0);
                addr = ufp_addr[INDEX_HIGH:INDEX_LOW];

                f_state_next = csb ? f_tag : f_idle;
            end
            f_tag: begin
                addr = ufp_addr[INDEX_HIGH:INDEX_LOW];

                hit = (tag_dout == ufp_addr_d[TAG_HIGH:TAG_LOW]) & valid_out;

                if (hit) begin
                    csb = (ufp_read != '0);
                    ufp_resp = '1;
                    
                    f_state_next = csb ? f_tag : f_idle;
                end else begin
                    f_state_next = f_wait;
                end
            end
            f_wait: begin
                //Wait for response on current thing
                if (dfp_resp & (ufp_addr_d[INDEX_HIGH:INDEX_LOW] == dfp_raddr[INDEX_HIGH:INDEX_LOW])) begin
                    f_state_next = f_recheck;
                end
            end
            f_recheck: begin
                //Reread cache
                csb = '1;
                addr = ufp_addr_d[INDEX_HIGH:INDEX_LOW];

                f_state_next = f_tag; 
            end
            default: begin
                f_state_next = f_idle;
            end
        endcase

        case (b_state) 
            b_idle: begin
                if (!pfetch_full) begin
                    pfetch_check = '1;
                    pfetch_check_addr = pfetch_addr_p1[INDEX_HIGH : INDEX_LOW];
                    pfetch_addr_next = pfetch_addr_p1;

                    inflight_check = '1;
                    inflight_raddr= pfetch_addr_p1[INDEX_HIGH:INDEX_LOW];

                    b_state_next = b_check;          //If no hard miss, we try to prefetch if prefetcher's not full
                end
            end
            b_check: begin
                //Check if its already in the cache
                if (f_state == f_wait & !miss_inflight_next) begin
                    if (inflight_out) begin
                        miss_inflight_next = '1;
                        
                        pfetch_check = '1;
                        pfetch_check_addr = pfetch_addr_p1[INDEX_HIGH : INDEX_LOW];
                        pfetch_addr_next = pfetch_addr_p1;
                    end else begin
                        b_state_next = b_alloc;
                    end
                end else if ((pfetch_valid_out & (pfetch_tag_out == pfetch_addr[TAG_HIGH:TAG_LOW])) | inflight_out) begin
                    b_state_next = b_idle;
                end else begin
                    b_state_next = b_prefetch;
                end
            end
            b_prefetch: begin
                dfp_addr = pfetch_addr;
                dfp_read = !rst; 
                
                if (dfp_acc & !pfetch_full) begin
                    pfetch_check = '1;
                    pfetch_check_addr = pfetch_addr_p1[INDEX_HIGH:INDEX_LOW];
                    inflight_check = '1;
                    inflight_raddr= pfetch_addr_p1[INDEX_HIGH:INDEX_LOW];
                    pfetch_addr_next = pfetch_addr_p1;
                end
                if (dfp_acc) begin
                    inflight_web = '1;
                    inflight_waddr = pfetch_addr[INDEX_HIGH:INDEX_LOW];

                    b_state_next = pfetch_full ? b_idle : b_check;
                end
            end
            b_alloc: begin
                dfp_addr = ufp_addr_d;
                dfp_read = '1;

                if (dfp_acc & !pfetch_full) begin
                    pfetch_check = '1;
                    pfetch_check_addr = pfetch_addr_p1[INDEX_HIGH : INDEX_LOW];
                    pfetch_addr_next = pfetch_addr_p1;

                    inflight_check = '1;
                    inflight_raddr= pfetch_addr_p1[INDEX_HIGH:INDEX_LOW];
                end

                if (dfp_acc) begin
                    inflight_web = '1;
                    inflight_waddr = pfetch_addr[INDEX_HIGH:INDEX_LOW];

                    miss_inflight_next = '1;

                    b_state_next = b_check;
                end

            end
            default: begin
                b_state_next = b_idle;
            end
        endcase

        //Write if the dfp is not for dcache
        ufp_busy = '0;
        if (dfp_resp & !dfp_dcache_match) begin
            ufp_busy = '1;
            
            csb = '1;
            data_web = '1;
            tag_web = '1;
            valid_web = '1;
            addr = dfp_raddr[INDEX_HIGH:INDEX_LOW];

            inflight_resp_web = '1;
        end

        if (f_state != f_wait) begin
            miss_inflight_next = '0;
        end

        if (f_state != f_wait & f_state_next == f_wait & miss_inflight_next != '1) begin
            b_state_next = b_check;
            inflight_check = '1;
            inflight_raddr= ufp_addr_d[INDEX_HIGH:INDEX_LOW];

            pfetch_addr_next = ufp_addr_d;
        end

        if (ufp_interrupt) begin
            f_state_next = f_tag;
            b_state_next = b_idle;

            csb = '1;
            addr = ufp_addr[INDEX_HIGH:INDEX_LOW];

            pfetch_addr_next = ufp_addr;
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
        .dout0      (tag_dout),

        .clk1       (clk),
        .csb1       (~pfetch_check),
        .addr1      (pfetch_check_addr),
        .dout1      (pfetch_tag_out)
    );

    dp_ff_array_rwr #(
        .S_INDEX (SET_NUM_LOG2),
        .WIDTH   (1)
    ) valid_array (
        .clk    (clk),
        .rst    (rst),

        .csb0   (~csb),
        .web0   (~valid_web),
        .addr0  (addr),
        .din0   ('1),
        .dout0  (valid_out),

        .csb1   (~pfetch_check),
        .addr1  (pfetch_check_addr),
        .dout1  (pfetch_valid_out)
    );

    dp_ff_array_rwr2 #(
        .S_INDEX (SET_NUM_LOG2),
        .WIDTH   (1)
    ) inflight_array (
        .clk    (clk),
        .rst    (rst),

        // Port 0 RW: mark inflight on dfp_acc
        .csb0   (~inflight_web),
        .web0   (~inflight_web),
        .addr0  (inflight_waddr),
        .din0   ('1),
        .dout0  (),                         // unused, writes only

        // Port 1 RO: check if demand address is already inflight
        .csb1   (~inflight_check),
        .addr1  (inflight_raddr),
        .dout1  (inflight_out),

        //, clear on dfp_resp
        .web2(~inflight_resp_web),
        .addr2(inflight_resp_addr),
        .din2('0)
    );


endmodule
