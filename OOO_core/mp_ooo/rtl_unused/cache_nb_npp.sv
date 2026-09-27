/*
    NON BLOCKING CACHE
    USE FOR D-CACHE

    UFP INTERFACE DETAILS:
    - ON HIT: ACC = 1, RESP = 1
    - ON MISS: ACC = 1, RESP = 0
    - ON MSHR: ACC = 0, RESP = 1

    UFP INTERFACE NOTES:
    - HOLD THE REQUEST UNTIL ACC = 1
    - REQ_ID ISSUED UPON MISS, UFP NEEDS TO SAVE IT
    - PLEASE DON'T SEND A STORE AFTER LOAD IF BOTH HAVE THE SAME ADDRESS, AND LOAD HAS NOT BEEN RESPONDED YET
    
    DFP INTERFACE NOTES:
    - REQUEST WILL BE HELD UNTIL ACC IS HIGH, MAKE SURE ACC IS HIGH ONLY AFTER REQUEST IS PROCESSED FULLY
    - MAKE SURE DFP TAKES INTO ACCOUNT NUM_MSHR AS MAX_REQUEST COUNT, TO MAKE SURE NO OVERFLOW IN FIFO
    - PASS THROUGH THE RELEVANT ADDRESS UPON RETURNING DATA

    POTENTIAL IMPROVEMENTS:
    - EXPERIMENT WITH ASSOCIATIVITY / CACHE SIZE
    - MERGE MSHRS WITH SAME TAG
*/

module cache_nb
import rv32im_types::*;
import cache_types::*;
import params::*;
#(
    parameter LINE_SIZE = CACHE_LINE_SIZE,
    parameter NUM_MSHR = DCACHE_NUM_MSHR
)(
    input   logic           clk,
    input   logic           rst,

    // cpu side signals, ufp -> upward facing port
    input   logic   [31:0]          ufp_addr,
    input   logic   [3:0]           ufp_rmask,
    input   logic   [3:0]           ufp_wmask,
    output  logic   [LINE_SIZE-1:0] ufp_rdata,
    input   logic   [31:0]          ufp_wdata,
    output  logic                   ufp_resp, 

    // non-blocking handshake signals
    output  logic                           ufp_acc,
    output  logic   [$clog2(NUM_MSHR)-1:0]  ufp_req_id,
    output  logic   [$clog2(NUM_MSHR)-1:0]  ufp_resp_id,

    // memory side signals, dfp -> downward facing port
    output  logic   [31:0]          dfp_addr,
    output  logic                   dfp_read,
    output  logic                   dfp_write,
    input   logic   [LINE_SIZE-1:0] dfp_rdata,
    output  logic   [LINE_SIZE-1:0] dfp_wdata,
    input   logic                   dfp_resp,

    //To check which MSHR corresponds to
    input   logic   [31:0]          dcache_raddr,    
    input   logic                   dfp_acc,      

    //Tell icache if the request is for dcache
    output  logic                   dfp_dcache_match 
); 

//Registered Inputs
logic   [31:0]  ufp_addr_d;
logic   [3:0]   ufp_rmask_d;
logic   [3:0]   ufp_wmask_d;
logic   [31:0]  ufp_wdata_d;

logic [3:0] csb;
logic [3:0] addr, addr_w, sram_addr;

logic [3:0] data_web;
logic [31:0] data_wmask;
logic [255:0] data_din;
logic [255:0] data_dout[4];
logic [3:0] tag_web;
logic [22:0] tag_din;
logic [22:0] tag_dout[4];
logic [3:0] valid_web;
logic valid_in;
logic valid_out[4];
logic dirty_in;
logic dirty_out[4];

//PLRU Signals
logic plru_web;
logic [2:0] plru_out;
logic [2:0] plru_in;
logic [1:0] way_s;

//For f_tag matching
logic hit;
logic [1:0] matched_way;

//Hazard detection
logic sram_wr_pending;

//Non-Blocking Variables
logic [31:0]            mshr_addr       [NUM_MSHR];  
logic [3:0]             mshr_rmask      [NUM_MSHR];
logic [3:0]             mshr_wmask      [NUM_MSHR];
logic [31:0]            mshr_wdata      [NUM_MSHR];
logic [LINE_SIZE-1:0]   mshr_wb_data    [NUM_MSHR];
logic [31:0]            mshr_wb_addr    [NUM_MSHR];
logic [1:0]             mshr_way_s      [NUM_MSHR];
logic [LINE_SIZE-1:0]   mshr_line_data  [NUM_MSHR], mshr_line_data_next[NUM_MSHR];  
logic                   mshr_line_valid [NUM_MSHR], mshr_line_valid_next[NUM_MSHR];

logic [$clog2(NUM_MSHR)-1:0] free_mshr;         //Which mshr slot can be filled in
logic mshr_available;

logic [$clog2(NUM_MSHR)-1:0] service_mshr;      //Which mshr slot can start writeback
logic mshr_servicable;

logic [$clog2(NUM_MSHR)-1:0] wr_pending_mshr;   //Which mshr need to write to SRAM
logic mshr_wr_pending;

logic [$clog2(NUM_MSHR)-1:0] matching_mshr;
logic mshr_addr_match;                          //Is the incoming miss already in an mshr?

//Each MSHR has its own states
enum integer unsigned {
    mshr_idle,
    mshr_write,
    mshr_alloc,
    mshr_wait
} mshr_state[NUM_MSHR], mshr_state_next[NUM_MSHR];

//Front end states
typedef enum logic {
    f_idle,
    f_tag
} f_state_t;
f_state_t f_state, f_state_next;

always_ff @(posedge clk) begin
    if (rst) begin
        for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
            mshr_state      [i] <= mshr_idle;
            mshr_addr       [i] <= '0;
            mshr_rmask      [i] <= '0;
            mshr_wmask      [i] <= '0;
            mshr_wdata      [i] <= '0;
            mshr_wb_data    [i] <= '0;
            mshr_wb_addr    [i] <= '0;
            mshr_way_s      [i] <= '0;
            mshr_line_data  [i] <= '0;    
            mshr_line_valid [i] <= '0;    
        end
        f_state <= f_idle;
    end else begin
        f_state <= f_state_next;
        for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
            mshr_state[i] <= mshr_state_next[i];
        end
        case (f_state) 
            //Latch incoming request
            f_idle: begin
                ufp_addr_d  <= ufp_addr;
                ufp_rmask_d <= ufp_rmask;
                ufp_wmask_d <= ufp_wmask;
                ufp_wdata_d <= ufp_wdata;
            end
            f_tag: begin
                //Only latch if there is an incoming request
                if (ufp_resp & csb[3]) begin
                    ufp_addr_d  <= ufp_addr;
                    ufp_rmask_d <= ufp_rmask;
                    ufp_wmask_d <= ufp_wmask;
                    ufp_wdata_d <= ufp_wdata;
                end

                //If not a hit, the available mshr will latch for writeback
                if (mshr_available & !hit & !mshr_addr_match) begin
                    mshr_addr[free_mshr]  <= ufp_addr_d;
                    mshr_rmask[free_mshr] <= ufp_rmask_d;
                    mshr_wmask[free_mshr] <= ufp_wmask_d;
                    mshr_wdata[free_mshr] <= ufp_wdata_d;
                    mshr_wb_data[free_mshr] <= data_dout[way_s];
                    mshr_wb_addr[free_mshr] <= {tag_dout[way_s], ufp_addr_d[8:5], 5'd0};
                    mshr_way_s[free_mshr] <= way_s;
                end
            end
            default: begin end 
        endcase
        for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
            mshr_line_data  [i] <= mshr_line_data_next[i];    
            mshr_line_valid [i] <= mshr_line_valid_next[i];
        end
    end
end

//Find a free MSHR (match first available)
always_comb begin
    mshr_available = '0;
    free_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if (mshr_state[i] == mshr_idle && !mshr_available) begin
            mshr_available = '1;
            free_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end

//Find a servicable MSHR (match first available)
always_comb begin
    mshr_servicable = '0;
    service_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if ((mshr_state[i] == mshr_write || mshr_state[i] == mshr_alloc) && !mshr_servicable) begin
            mshr_servicable = '1;
            service_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end    

//Find a MSHR that needs to write to SRAM (match first available)
always_comb begin
    mshr_wr_pending = '0;
    wr_pending_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if ((mshr_state[i] == mshr_wait) && !mshr_wr_pending && mshr_line_valid[i]) begin
            mshr_wr_pending = '1;
            wr_pending_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end    

//Check if any mshr matches the incoming request (only 1 should match at any given time)
always_comb begin
    mshr_addr_match = '0;
    matching_mshr = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if (mshr_state[i] != mshr_idle && mshr_addr[i][31:5] == ufp_addr_d[31:5]) begin
            mshr_addr_match = '1;
            matching_mshr = $clog2(NUM_MSHR)'(i);
        end
    end
end

always_comb begin
    ufp_rdata = '0;
    ufp_resp = '0;
    dfp_addr = '0;
    dfp_read = '0;
    dfp_write = '0;
    dfp_wdata = '0;

    ufp_req_id = '0;
    ufp_resp_id = '0;


    csb = '0;
    addr = '0;
    addr_w = '0;
    sram_addr = '0;
    data_web = '0;
    data_wmask = '0;
    data_din = '0;
    tag_web = '0;
    tag_din = '0;
    valid_web = '0;
    valid_in = '0;
    dirty_in = '0;
    plru_web = '0;
    plru_in = '0;

    hit = '0;
    matched_way = '0;

    sram_wr_pending = '0;

    ufp_acc = '0;

    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        mshr_state_next[i] = mshr_state[i];
        mshr_line_data_next[i]  = mshr_line_data[i];
        mshr_line_valid_next[i] = mshr_line_valid[i];
    end 

    unique casez (plru_out)
        3'b00? : way_s = 2'd0;
        3'b01? : way_s = 2'd1;
        3'b1?0 : way_s = 2'd2;
        3'b1?1 : way_s = 2'd3;
        default: way_s = 2'd0;
    endcase

    unique case (f_state)
        f_idle: begin
            
            if (mshr_wr_pending) begin
                csb[mshr_way_s[wr_pending_mshr]] = '1;
                data_web[mshr_way_s[wr_pending_mshr]] = '1;  
                tag_web[mshr_way_s[wr_pending_mshr]] = '1;  
                sram_addr = mshr_addr[wr_pending_mshr][8:5];   
                addr_w    = mshr_addr[wr_pending_mshr][8:5];
                data_wmask = '1;
                dirty_in = '0;
                data_din = mshr_line_data[wr_pending_mshr];
                if (mshr_wmask[wr_pending_mshr] != '0) begin
                    for (integer unsigned b = 0; b < 4; b++) begin
                        if (mshr_wmask[wr_pending_mshr][b])
                            data_din[mshr_addr[wr_pending_mshr][4:2]*32 + b*8 +: 8] = mshr_wdata[wr_pending_mshr][b*8 +: 8];
                    end
                    dirty_in = '1;
                end
                valid_web[mshr_way_s[wr_pending_mshr]] = '1;
                valid_in  = '1;

                tag_din   = mshr_addr[wr_pending_mshr][31:9];   
            end else begin
                csb = {4{((ufp_wmask != '0) | (ufp_rmask != '0))}};
                addr = ufp_addr[8:5];
                sram_addr = ufp_addr[8:5];
            end

            f_state_next = (csb[3] & !mshr_wr_pending) ? f_tag : f_idle;
        end
        f_tag: begin
            addr = ufp_addr[8:5];
            addr_w = ufp_addr_d[8:5];
            tag_din = ufp_addr_d[31:9];
            sram_wr_pending = (ufp_wmask_d != '0);

            sram_addr = sram_wr_pending ? ufp_addr_d[8:5] : ufp_addr[8:5];

            for (integer unsigned i = 0; i < 4; i += 1) begin
                if (tag_dout[i] == tag_din && valid_out[i]) begin
                    hit = '1;
                    matched_way = 2'(i);
                end
            end

            if (hit) begin
                csb = {4{(((ufp_wmask != '0) | (ufp_rmask != '0)) & !sram_wr_pending)}};
                ufp_acc = '1;

                //Handle reads
                ufp_rdata = data_dout[matched_way];   //Clamp to lower word
                ufp_resp = '1;

                //Handle Writes
                if (sram_wr_pending) begin    
                    csb[matched_way] = '1;
                    data_web[matched_way] = '1; 
                    tag_web[matched_way] = '1;
                    data_wmask = {28'd0, ufp_wmask_d} << ({2'b0, ufp_addr_d[4:2]} << 2);
                    data_din = {224'd0, ufp_wdata_d} << ({5'b0, ufp_addr_d[4:2]} << 5);
                    dirty_in = '1;
                end 

                //Update PLRU
                plru_web = '1;
                plru_in = plru_out;
                case (matched_way)
                    2'd0: begin plru_in[2] = '1;  plru_in[1] = '1; end
                    2'd1: begin plru_in[2] = '1;  plru_in[1] = '0; end
                    2'd2: begin plru_in[2] = '0;  plru_in[0] = '1; end
                    2'd3: begin plru_in[2] = '0;  plru_in[0] = '0; end
                endcase

                f_state_next = csb[3] & !sram_wr_pending ? f_tag : f_idle;
            end else begin
                //Handle MSHR
                f_state_next = f_idle;
                if (mshr_addr_match && (ufp_wmask_d == '0)) begin
                    ufp_acc = '1;
                    ufp_req_id = matching_mshr;
                end else if (mshr_available & !mshr_addr_match) begin
                    ufp_acc = '1;
                    ufp_req_id = free_mshr;

                    mshr_state_next[free_mshr] = dirty_out[way_s] && valid_out[way_s] ? mshr_write : mshr_alloc;

                    //Invalidate the cacheline that is writing back
                    valid_web[way_s] = '1;

                    //Update PLRU
                    plru_web = '1;
                    plru_in = plru_out;
                    case (way_s)
                        2'd0: begin plru_in[2] = '1;  plru_in[1] = '1; end
                        2'd1: begin plru_in[2] = '1;  plru_in[1] = '0; end
                        2'd2: begin plru_in[2] = '0;  plru_in[0] = '1; end
                        2'd3: begin plru_in[2] = '0;  plru_in[0] = '0; end
                    endcase
                end
            end
        end
        default: f_state_next = f_idle;
    endcase

    //START SERVICING NB CACHE
    if (mshr_servicable) begin case (mshr_state[service_mshr])
        mshr_write: begin
            dfp_addr  = {mshr_wb_addr[service_mshr][31:5], 5'd0};
            dfp_write = '1;
            dfp_wdata = mshr_wb_data[service_mshr];

            mshr_state_next[service_mshr] = dfp_acc ? mshr_alloc : mshr_write;
        end
        mshr_alloc: begin
            dfp_addr = {mshr_addr[service_mshr][31:5], 5'd0};
            dfp_read = '1;

            // Go to resp for now, wait until 
            mshr_state_next[service_mshr] = dfp_acc ? mshr_wait : mshr_alloc;
        end
        default: ;
    endcase end

    //DFP Response Checks (only one of these should be true at a time)
    dfp_dcache_match = '0;
    for (integer unsigned i = 0; i < NUM_MSHR; i++) begin
        if (mshr_state[i] == mshr_wait) begin
            if (dfp_resp && dcache_raddr[31:5] == mshr_addr[i][31:5]) begin
                mshr_line_valid_next[i] = '1;
                mshr_line_data_next[i] = dfp_rdata;
                dfp_dcache_match = '1;
            end 
        end
    end

    //Send to idle once we can write to SRAM
    if (mshr_wr_pending && (f_state == f_idle)) begin
        mshr_state_next[wr_pending_mshr] = mshr_idle;
        mshr_line_valid_next[wr_pending_mshr] = '0;

        //Send result to output
        ufp_resp = '1;
        ufp_resp_id = wr_pending_mshr;
        ufp_rdata = data_din;
    end

end

generate for (genvar i = 0; i < 4; i++) begin : arrays
    mp_cache_data_array data_array (
        .clk0   (clk),          
        .csb0   (~csb[i]),      
        .web0   (~data_web[i]),   
        .addr0  (sram_addr),
        .wmask0 (data_wmask),
        .din0   (data_din),
        .dout0  (data_dout[i])
    );
    mp_cache_tag_array tag_array (
        .clk0   (clk),          
        .csb0   (~csb[i]), 
        .web0   (~tag_web[i]), 
        .addr0  (sram_addr),
        .din0   ({tag_din, dirty_in}),
        .dout0  ({tag_dout[i], dirty_out[i]})
    );
    dp_ff_array_reg valid_array (
        .clk       (clk),
        .rst       (rst),

        // READ PORT
        .csb0       (~csb[i]),
        .web0       ('1),
        .addr0      (addr),
        .din0       ('0),
        .dout0      (valid_out[i]),

        // WRITE PORT
        .csb1  (~valid_web[i]),
        .web1  (~valid_web[i]),
        .addr1 (addr_w),
        .din1  (valid_in),
        .dout1 ()
    );
end endgenerate

//Use for PLRU
dp_ff_array #(
    .S_INDEX    (4),
    .WIDTH      (3)
) lru_array (
    .clk  (clk),
    .rst  (rst),

    // READ PORT
    .csb0  (~csb[3]),
    .web0  ('1),
    .addr0 (addr),
    .din0  ('0),
    .dout0 (plru_out),

    // WRITE PORT
    .csb1  (~plru_web),
    .web1  (~plru_web),
    .addr1 (addr_w),
    .din1  (plru_in),
    .dout1 ()
);

endmodule