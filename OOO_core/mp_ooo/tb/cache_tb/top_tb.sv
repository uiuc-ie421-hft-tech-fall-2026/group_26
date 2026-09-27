    logic   [31:0]  ufp_addr;
    logic   [3:0]   ufp_rmask;
    logic   [3:0]   ufp_wmask;
    logic   [31:0]  ufp_rdata;
    logic   [31:0]  ufp_wdata;
    logic           ufp_resp;

    mem_itf #(.DWIDTH(256)) mem_itf(.*);

    memory_model memory_model(.itf(mem_itf));

    cache dut (
        .dfp_addr(mem_itf.addr[0]),
        .dfp_read(mem_itf.read[0]),
        .dfp_write(mem_itf.write[0]),
        .dfp_rdata(mem_itf.rdata[0]),
        .dfp_wdata(mem_itf.wdata[0]),
        .dfp_resp(mem_itf.resp[0]),
        .*
    );

    parameter int SIM_TAGS = 16;
    parameter int NUM_INDEX = 16;
    parameter int NUM_OFFSET = 32;
    parameter int NUM_WAY = 4;

    bit passed;

    //Golden Model Sims
    golden_line_t golden_cache [NUM_INDEX][NUM_WAY];
    logic [2:0] golden_plru [NUM_INDEX];
    logic [255:0] golden_memory [SIM_TAGS][NUM_INDEX];

    logic [31:0] golden_wdata;
    logic [31:0] golden_rdata;
    logic [3:0] golden_wmask;

    logic golden_hit;
    logic golden_writeback;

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

    // int j;

    ///////////////////
    ////// TASKS //////
    ///////////////////

    task init_golden_model();
        for (int i = 0; i < NUM_INDEX; i++) begin
            for (int j = 0; j < NUM_WAY; j++) begin
                golden_cache[i][j] = '0; 
            end
            golden_plru[i] = '0;
        end

        for (int tag = 0; tag < SIM_TAGS; tag++) begin
            for (int index = 0; index < NUM_INDEX; index++) begin

                logic [7:0] pattern;
                pattern = {tag[3:0], index[3:0]};

                for (int b = 0; b < 32; b++) begin
                    golden_memory[tag][index][b*8 +: 8] = pattern;
                end

            end
        end

        golden_wdata = '0;
        golden_rdata = '0;
        golden_wmask = '0;

        golden_hit = '0;
        golden_writeback = '0;
    endtask

    task golden_model_read(input int tag, input int index, input int offset, input ufp_mask_t mask);

        int hit_way, replace_way;
        mask = mask;

        golden_hit = '0;
        hit_way = -1;

        golden_writeback = '0;
        golden_rdata = '0;


        //Check hit
        for (int w = 0; w < NUM_WAY; w++) begin
            if (golden_cache[index][w].valid && int'(golden_cache[index][w].tag) == tag) begin
                golden_hit = '1;
                hit_way = w;
            end
        end

        if (golden_hit) begin
            golden_rdata = golden_cache[index][hit_way].data[offset*8 +: 32];
            golden_plru_update(index, hit_way);
        end else begin
            // Fetch from memory
            golden_rdata = golden_memory[tag][index][offset*8 +: 32];

            // Replace using PLRU

            golden_plru_select(index, replace_way);

            // Writeback if dirty
            if (golden_cache[index][replace_way].valid && golden_cache[index][replace_way].dirty) begin
                golden_writeback = '1;
                golden_memory[golden_cache[index][replace_way].tag][index] = golden_cache[index][replace_way].data;
            end

            // Fill cache line
            golden_cache[index][replace_way].valid = '1;
            golden_cache[index][replace_way].tag = tag[22:0];
            golden_cache[index][replace_way].data = golden_memory[tag][index];
            golden_cache[index][replace_way].dirty = '0;

            golden_plru_update(index, replace_way);
        end
    endtask

    task golden_model_write(input int tag, input int index, input int offset, input ufp_mask_t mask, input logic [31:0] wdata);

        int hit_way, replace_way;

        golden_wmask = mask;
        golden_wdata = wdata;

        golden_hit = '0;
        hit_way = -1;

        golden_writeback = '0;

        //Check hit
        for (int w = 0; w < NUM_WAY; w++) begin
            if (golden_cache[index][w].valid && int'(golden_cache[index][w].tag) == tag) begin
                golden_hit = '1;
                hit_way = w;
            end
        end

        if (golden_hit) begin
            for (int b = 0; b < 4; b++) begin
                if (golden_wmask[b]) begin
                    golden_cache[index][hit_way].data[(offset + b)*8 +: 8] = golden_wdata[b*8 +: 8];
                end
            end
            golden_cache[index][hit_way].dirty = '1;
            golden_plru_update(index, hit_way);
        end else begin
            // Replace using PLRU
            golden_plru_select(index, replace_way);

            // Writeback if dirty
            if (golden_cache[index][replace_way].valid && golden_cache[index][replace_way].dirty) begin
                golden_writeback = '1;
                golden_memory[golden_cache[index][replace_way].tag][index] = golden_cache[index][replace_way].data;
            end

            // Fill cache line
            golden_cache[index][replace_way].valid = '1;
            golden_cache[index][replace_way].tag = tag[22:0];
            golden_cache[index][replace_way].data = golden_memory[tag][index];
            golden_cache[index][replace_way].dirty = '1;

            for (int b = 0; b < 4; b++) begin
                if (golden_wmask[b]) begin
                    golden_cache[index][replace_way].data[(offset + b)*8 +: 8] = golden_wdata[b*8 +: 8];
                end
            end

            golden_plru_update(index, replace_way);
        end
    endtask

    task golden_plru_select(input int index, output int way);
        unique casez (golden_plru[index])
            3'b00? : way = 0;
            3'b01? : way = 1;
            3'b1?0 : way = 2;
            3'b1?1 : way = 3;
            default: way = -1;
        endcase
    endtask

    task golden_plru_update(input int index, input int way);
        case (way)
            0: begin
                golden_plru[index][2] = '1;
                golden_plru[index][1] = '1;
            end
            1: begin
                golden_plru[index][2] = '1;
                golden_plru[index][1] = '0;
            end
            2: begin
                golden_plru[index][2] = '0;
                golden_plru[index][0] = '1;
            end
            3: begin
                golden_plru[index][2] = '0;
                golden_plru[index][0] = '0;
            end
        endcase
    endtask

    task cache_read(input int tag, input int index, input int offset, input ufp_mask_t mask);
        ufp_addr_t addr;

        index_bound : assert (index     >= 0    && index    < NUM_INDEX);
        tag_bound   : assert (tag       >= 0    && tag      < SIM_TAGS);
        offset_bound: assert (offset    >= 0    && offset   < NUM_OFFSET);
        
        addr.tag    = type(addr.tag)'(tag);
        addr.index  = type(addr.index)'(index);
        addr.offset = type(addr.offset)'(offset);

        ufp_addr    = addr;
        ufp_wdata   = '0;
        ufp_wmask   = '0;
        ufp_rmask   = mask;
    endtask

    task cache_write(input int tag, input int index, input int offset, input ufp_mask_t mask, input logic [31:0] wdata);
        ufp_addr_t addr;
        
        index_bound : assert (index     >= 0    && index    < NUM_INDEX);
        tag_bound   : assert (tag       >= 0    && tag      < SIM_TAGS);
        offset_bound: assert (offset    >= 0    && offset   < NUM_OFFSET);

        addr.tag    = type(addr.tag)'(tag);
        addr.index  = type(addr.index)'(index);
        addr.offset = type(addr.offset)'(offset);

        ufp_addr    = addr;
        ufp_wdata   = wdata;
        ufp_wmask   = mask;
        ufp_rmask   = '0;
    endtask

    task compare_output(input bit write_or_read, input bit hit, input bit writeback);
        if (!(
            (hit == golden_hit) &&
            (writeback == golden_writeback) &&
            (write_or_read || (golden_rdata == ufp_rdata))
        )) begin
            passed = '0;

            $error("\n========== CACHE TB MISMATCH ==========");
            $display("Operation   : %s", write_or_read ? "WRITE" : "READ");

            $display("Hit         : DUT=%0d  GOLDEN=%0d", hit, golden_hit);
            $display("Writeback   : DUT=%0d  GOLDEN=%0d", writeback, golden_writeback);

            if (!write_or_read) begin
                $display("Read Data   : DUT=0x%08h  GOLDEN=0x%08h", ufp_rdata, golden_rdata);
            end

            $display("---------------------------------------");
            $display("Inputs:");
            $display("Addr        : 0x%08h", ufp_addr);
            $display("Mask        : 0x%0h", ufp_wmask | ufp_rmask);
            $display("Write Data  : 0x%08h", ufp_wdata);
            $display("=======================================\n");

            $fatal;
        end
    endtask

    task verify_cache_rand();
        // ufp_addr_t addr;

        for (idx = 0; idx < 16; idx++) begin
            for (mask = mask.first();; mask = mask.next()) begin
                for (offset = 0; offset < 32; offset += 4) begin
                    //Constrained Randomization
                    std::randomize(tag_rand);

                    std::randomize(wdata);

                    std::randomize(write_or_read);

                    //Start Driving The DUT
                    writeback = '0;

                    if (write_or_read) begin
                        golden_model_write(int'(tag_rand), idx, offset, mask, wdata);
                        cache_write(int'(tag_rand), idx, offset, mask, wdata);
                    end else begin
                        golden_model_read(int'(tag_rand), idx, offset, mask);
                        cache_read(int'(tag_rand), idx, offset, mask);
                    end

                    // Count cycles until response (at least 1 cycle)
                    @(posedge clk);
                    #0.5; hit = ufp_resp;

                    while (!ufp_resp) begin
                        @(posedge clk); #0.5;

                        if (mem_itf.write[0])
                            writeback = '1;
                    end

                    compare_output(write_or_read, hit, writeback);
                end

                if (mask == mask.last()) break;
            end
        end

    endtask : verify_cache_rand

    task verify_cache_hits();
    
        std::randomize(idx) with {
            idx inside {[0:15]};
        };

        // tag_pool.shuffle();

        for (int i = 0; i < 5; i++)
            hit_tags[i] = tag_pool[i];

        //Fill in initial lines
        for (int i = 0; i < 4; i++) begin
            tag_rand = hit_tags[i];
            cache_read(int'(tag_rand), idx, 0, ufp_mask_w0);
            wait(!ufp_resp);
            wait(ufp_resp);
        end

        //Start Accesses, this should always hit
        for (int i = 0; i < 1000; i++) begin
            for (int j = 0; j < 4; j++) begin
                hit = '0;

                tag_rand = hit_tags[j];
                cache_read(int'(tag_rand), idx, 0, ufp_mask_w0);

                // Count cycles until response (at least 1 cycle)
                @(posedge clk);
                #0.5; hit = ufp_resp;

                if (hit == '0) begin
                    $error("\n========== CACHE TB MISMATCH ==========");
                    $display("Operation   : READ");

                    $display("Hit         : DUT=%0d  GOLDEN=1", hit);
                    $display("Writeback   : DUT=%0d  GOLDEN=0", writeback);

                    $display("---------------------------------------");
                    $display("Inputs:");
                    $display("Addr        : 0x%08h", ufp_addr);
                    $display("Mask        : 0xFF");
                    $display("=======================================\n");

                    $fatal;
                end

                wait(ufp_resp);
            end
        end

    endtask : verify_cache_hits

    task verify_cache_miss();
    
        std::randomize(idx) with {
            idx inside {[0:15]};
        };

        tag_pool.shuffle();

        for (int i = 0; i < 5; i++)
            hit_tags[i] = tag_pool[i];

        //Fill in initial lines
        for (int i = 0; i < 5; i++) begin
            tag_rand = hit_tags[i];
            cache_read(int'(tag_rand), idx, 0, ufp_mask_w0);
            wait(!ufp_resp);
            wait(ufp_resp);
        end

        //Start Accesses, this should always miss
        for (int i = 0; i < 1000; i++) begin
            for (int j = 0; j < 5; j++) begin
                hit = '0;

                cache_read(int'(hit_tags[j]), idx, 0, ufp_mask_w0);

                @(posedge clk);
                #0.5; hit = ufp_resp;

                //Check Response
                if (hit == '1) begin
                    $error("\n========== CACHE TB MISMATCH ==========");
                    $display("Operation   : READ");

                    $display("Hit         : DUT=%0d  GOLDEN=0", hit);
                    $display("Writeback   : DUT=%0d  GOLDEN=0", writeback);

                    $display("---------------------------------------");
                    $display("Inputs:");
                    $display("Addr        : 0x%08h", ufp_addr);
                    $display("Mask        : 0xFF");
                    $display("=======================================\n");

                    $fatal;
                end

                wait(ufp_resp);
            end
        end

    endtask : verify_cache_miss

    task verify_cache_plru();
        /*  
            PLRU TEST
            000	X X X X
            110	0 X X X
            011	0 X 2 X
            101	0 1 2 X
            000	0 1 2 3 -> Access 0
            110	0 1 2 3 -> Access 2
            011	0 1 2 3 -> Next Eviction is line 1!
            101	0 4 2 3
        */

        std::randomize(idx) with {
            idx inside {[0:15]};
        };

        for (int i = 0; i < 5; i++)
            hit_tags[i] = i[3:0];

        //Fill in initial lines (write to check writeback)
        cache_write(int'(hit_tags[0]), idx, 0, ufp_mask_w0, 32'd01);
        wait(!ufp_resp); wait(ufp_resp);
        cache_write(int'(hit_tags[2]), idx, 0, ufp_mask_w0, 32'd01);
        wait(!ufp_resp); wait(ufp_resp);
        cache_write(int'(hit_tags[1]), idx, 0, ufp_mask_w0, 32'd01);
        wait(!ufp_resp); wait(ufp_resp);
        cache_write(int'(hit_tags[3]), idx, 0, ufp_mask_w0, 32'd01);
        wait(!ufp_resp); wait(ufp_resp);

        //Access next 2 lines (hits)
        for (int k = 0; k < 2; k++) begin
            cache_read((k == 0) ? int'(hit_tags[0]) : int'(hit_tags[2]), idx, 0, ufp_mask_w0);

            @(posedge clk);
            #0.5; hit = ufp_resp;

            if (hit == '0) begin
                $error("Expected hit but got miss. Addr=%h", ufp_addr);
                $fatal;
            end

            wait(ufp_resp);
        end

        //Access line 4 (evict line 1)
        cache_read(int'(hit_tags[4]), idx, 0, ufp_mask_w0);

        writeback = '0;
        @(posedge clk);
        #0.5; hit = ufp_resp;
        
        if (hit == '1) begin
            $error("Expected miss but got hit. Addr=%h", ufp_addr);
            $fatal;
        end

        while (!ufp_resp) begin
            @(posedge clk); #0.5;
            if (mem_itf.write[0]) begin
                writeback = '1;

                if (mem_itf.addr[0][12:9] != hit_tags[1]) begin
                    $error("Evicted wrong line! Addr=%h", ufp_addr);
                    $fatal;
                end
            end
        end

        if (!writeback) begin
            $error("Expected writeback but none occurred");
            $fatal;
        end

    endtask : verify_cache_plru

    ///////////////////
    // INITIAL BLOCK //
    ///////////////////
    
    initial begin
        passed = '1;
        repeat (2) @(posedge clk);

        init_golden_model();

        for (int i = 0; i < 100; i++)
            verify_cache_rand();

        if (passed) begin
            $finish;
        end else begin
            $error("TB Error: Verification Failed");
            $fatal;
        end
    end
