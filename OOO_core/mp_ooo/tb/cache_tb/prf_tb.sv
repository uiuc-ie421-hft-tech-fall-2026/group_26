    logic   [31:0]  ufp_addr;
    logic           ufp_rmask;
    logic   [31:0]  ufp_rdata;
    logic           ufp_resp;

    mem_itf #(.DWIDTH(256)) mem_itf(.*);

    memory_model memory_model(.itf(mem_itf));

    cache_ro_dm_prf #(
        .LINE_SIZE(256),
        .UFP_LINE_SIZE(32),
        .SET_NUM_LOG2(4),
        .PFETCH_NUM_LOG2(4)
    ) dut (
        .dfp_addr(mem_itf.addr[0]),
        .dfp_read(mem_itf.read[0]),
        .dfp_rdata(mem_itf.rdata[0]),
        .dfp_resp(mem_itf.resp[0]),
        .*
    );

    assign mem_itf.write[0] = '0;
    assign mem_itf.wdata[0] = '0;

    parameter int SIM_TAGS = 16;
    parameter int NUM_INDEX = 16;
    parameter int NUM_OFFSET = 32;

    //Monitoring Signals
    int idx;
    ufp_mask_t mask;
    int offset;
    logic [3:0] tag_rand;
    logic [3:0] hit_tags[8];
    logic [31:0]  wdata;
    logic write_or_read;
    int cycle_count;
    bit writeback;
    logic hit;
    logic [3:0] tag_pool[16] = '{0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15};

    ///////////////////
    ////// TASKS //////
    ///////////////////

    task cache_read(input int tag, input int index, input int offset);
        ufp_addr_t addr;

        index_bound : assert (index     >= 0    && index    < NUM_INDEX);
        tag_bound   : assert (tag       >= 0    && tag      < SIM_TAGS);
        offset_bound: assert (offset    >= 0    && offset   < NUM_OFFSET);
        
        addr.tag    = type(addr.tag)'(tag);
        addr.index  = type(addr.index)'(index);
        addr.offset = type(addr.offset)'(offset);

        ufp_addr    = addr;
        ufp_rmask   = '1;
    endtask

    ///////////////////
    // INITIAL BLOCK //
    ///////////////////
    
    initial begin
        repeat (2) @(posedge clk);

        //Test Prefetching (Should always hit)
        cache_read((32'haaaaa000 >> ($clog2(NUM_INDEX) + $clog2(NUM_OFFSET))),0,0);
        wait(ufp_resp);
        repeat(10) @ (posedge clk);

        cache_read((32'haaaaa000 >> ($clog2(NUM_INDEX) + $clog2(NUM_OFFSET))),1,0);
        wait(ufp_resp);
        repeat(10) @ (posedge clk);

        cache_read((32'haaaaa000 >> ($clog2(NUM_INDEX) + $clog2(NUM_OFFSET))),2,0);
        wait(ufp_resp);
        repeat(10) @ (posedge clk);

        cache_read((32'haaaaa000 >> ($clog2(NUM_INDEX) + $clog2(NUM_OFFSET))),3,0);
        wait(ufp_resp);
        repeat(10) @ (posedge clk);

        //Test Jump to Prefetch N + 2 (Should hit)

        cache_read((32'haaaaa000 >> ($clog2(NUM_INDEX) + $clog2(NUM_OFFSET))),5,0);
        wait(ufp_resp);
        repeat(10) @ (posedge clk);

        //Test Jump to out of range (Should miss)

        cache_read((32'haaaaa000 >> ($clog2(NUM_INDEX) + $clog2(NUM_OFFSET))),10,0);
        wait(ufp_resp);
        repeat(10) @ (posedge clk);

        $finish;
    end
