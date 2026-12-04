// Run the complete local-memory workloads against the real ownership RTL.
module tb_owned_workload;
    import rv32i_types::*;
    import nettsend_v1_pkg::*;
    localparam logic [63:0] FIRST_GENERATION = 64'habcde000_ffffffff;
    logic clk = 0, rst = 1, cpu_rst = 1;
    always #5 clk = ~clk;

    logic alloc_valid = 0, alloc_ready;
    logic [7:0] alloc_slot;
    logic [63:0] alloc_generation;
    logic write_valid = 0, write_ready, write_error;
    logic [7:0] write_slot;
    logic [63:0] write_generation;
    logic [15:0] write_offset;
    logic [31:0] write_data;
    logic [3:0] write_keep;
    logic group_valid = 0, group_ready, group_error;
    logic [7:0] group_slot;
    logic [63:0] group_generation;
    logic [15:0] group_size;
    logic desc_valid = 0, desc_ready, desc_error;
    message_descriptor_t descriptor;
    logic commit_valid = 0, commit_ready;
    message_context_t pkt_context;
    logic pkt_req_valid, pkt_req_ready, pkt_rsp_valid, pkt_rsp_ready;
    pkt_request_t pkt_req;
    pkt_response_t pkt_rsp;
    logic pkt_release_valid, pkt_release_ready, release_stale;
    release_request_t pkt_release;
    logic [15:0] occupancy;
    logic generation_exhausted;
    pkt_fault_t pkt_read_fault;
    logic [31:0] pkt_status;
    logic halted;
    logic [2:0] fault_code;
    logic [31:0] fault_pc, fault_inst, fault_value;
    logic [63:0] cycle_count, instret_count;
    core_trace_t trace;
    core_events_t events;

    packet_ownership #(.CONTEXT_GENERATION_RESET(FIRST_GENERATION - 64'd1)) owner (
        .discard_valid(1'b0), .discard_ready(), .discard_error(),
        .discard_slot(8'd0), .discard_generation(64'd0), .abort_valid(1'b0), .abort_ready(),
        .frame_read_valid(1'b0), .frame_read_ready(), .frame_read_slot('0), .frame_read_generation('0),
        .frame_read_offset('0), .frame_read_width(NETTSEND_WIDTH_BYTE),
        .frame_rsp_valid(), .frame_rsp_ready(1'b0), .frame_rsp_data(), .frame_rsp_fault(), .*
    );
    cpu_tcm #(.PACKET_V1(1)) cpu (
        .ticket_staging('0), .send_valid(), .send_ready(1'b0), .send_req(),
        .send_rsp_valid(1'b0), .send_rsp_ready(), .send_rsp('0),
        .rst(cpu_rst), .pkt_valid(1'b0), .pkt_len(16'd0), .pkt_pop(), .pkt_addr(), .pkt_rdata(32'd0),
        .mmio_addr(), .mmio_wdata(), .mmio_rmask(), .mmio_wmask(),
        .mmio_rdata('0), .mmio_resp(1'b0), .mmio_error(1'b0), .*
    );
    core_checker checker_i (.rst(cpu_rst), .*);

    localparam int MAX_INPUTS = 16;
    localparam int SLOT_BYTES = NETTSEND_FRAME_SLOT_BYTES;
    logic [7:0] sources [0:MAX_INPUTS*SLOT_BYTES-1];
    logic [15:0] sizes [0:MAX_INPUTS-1];
    int begin_byte[MAX_INPUTS];
    int start_offset, request_fd, release_fd;
    int resumed_releases;

    always @(posedge clk) begin
        if (rst) begin
            resumed_releases <= 0;
        end else begin
            if (release_stale || generation_exhausted)
                $fatal(1, "unexpected ownership fault in CPU integration");
            if (pkt_req_valid && pkt_req_ready)
                $fwrite(request_fd, "%0d %0d\n", pkt_req.offset, pkt_req.width);
            if (pkt_release_valid && pkt_release_ready) begin
                $fwrite(release_fd, "%016x %0d %0d\n",
                        pkt_release.context_generation, pkt_context.valid, events.pkt_order);
                resumed_releases <= resumed_releases + 1;
            end
        end
    end

    // Compact several synthetic input messages into one physical frame slot.
    // Leading/gap bytes prove the backend uses each descriptor's byte offset.
    task automatic stage_frame(input int start, input int count);
        logic [7:0] slot;
        logic [63:0] generation;
        int cursor, lane;
        alloc_valid = 1;
        #1;
        if (!alloc_ready) $fatal(1, "cannot allocate replay frame");
        slot = alloc_slot;
        generation = alloc_generation;
        @(negedge clk);
        alloc_valid = 0;
        cursor = 0;
        lane = 0;
        write_slot = slot;
        write_generation = generation;
        for (int i = start; i < start+count; i++) begin
            begin_byte[i] = cursor + 1;
            for (int n = -1; n < int'(sizes[i]); n++) begin
                write_data[8*lane +: 8] = n == -1 ? 8'hed : sources[i*SLOT_BYTES + start_offset + n];
                cursor++;
                lane++;
                if (lane == 4 || (i == start+count-1 && n == int'(sizes[i])-1)) begin
                    write_offset = 16'(cursor - lane);
                    write_keep = 4'((1 << lane) - 1);
                    write_valid = 1;
                    #1;
                    if (!write_ready || write_error) $fatal(1, "cannot fill replay frame");
                    @(negedge clk);
                    write_valid = 0;
                    lane = 0;
                end
            end
        end
        group_slot = slot;
        group_generation = generation;
        group_size = 16'(count);
        group_valid = 1;
        #1;
        if (!group_ready || group_error) $fatal(1, "cannot reserve replay descriptors");
        @(negedge clk);
        group_valid = 0;
        for (int i = start; i < start+count; i++) begin
            descriptor = '0;
            descriptor.slot = slot;
            descriptor.slot_generation = generation;
            descriptor.message_offset = 16'(begin_byte[i]);
            descriptor.message_length = sizes[i];
            descriptor.feed_sequence = 64'hfedcba98_76543210 + 64'(i);
            descriptor.ingress_timestamp = 64'h89abcdef_01234567 + 64'(i);
            desc_valid = 1;
            #1;
            if (!desc_ready || desc_error) $fatal(1, "cannot stage replay descriptors");
            @(negedge clk);
            desc_valid = 0;
        end
    endtask

    task automatic commit_frame();
        commit_valid = 1;
        #1;
        if (!commit_ready) $fatal(1, "cannot publish replay frame");
        @(negedge clk);
        commit_valid = 0;
    endtask

    initial begin
        string image, data, packet, lengths, trace_path, requests, releases, state_path, dump;
        int length, count, fd, state_fd, expected_status, expected_releases;
        logic [31:0] exit_pc;
        bit race, done;
        race = $test$plusargs("RACE");
        if (!$value$plusargs("IMAGE=%s", image) || !$value$plusargs("PACKET=%s", packet) ||
            !$value$plusargs("TRACE=%s", trace_path) || !$value$plusargs("REQUESTS=%s", requests) ||
            !$value$plusargs("RELEASES=%s", releases) || !$value$plusargs("STATE=%s", state_path) ||
            !$value$plusargs("LEN=%d", length) || !$value$plusargs("EXIT_PC=%h", exit_pc) ||
            !$value$plusargs("EXIT_STATUS=%d", expected_status))
            $fatal(1, "missing owned workload input");
        count = $test$plusargs("ABSENT") ? 0 : 1;
        sizes[0] = 16'(length);
        if ($value$plusargs("LENGTHS=%s", lengths)) begin
            if (!$value$plusargs("COUNT=%d", count) || count < 1 || count > MAX_INPUTS)
                $fatal(1, "invalid replay count");
            $readmemh(lengths, sizes, 0, count-1);
        end
        start_offset = 11;
        void'($value$plusargs("START_OFFSET=%d", start_offset));
        $readmemh(image, cpu.itcm.words);
        if ($value$plusargs("DTCM=%s", data))
            $readmemh(data, cpu.dtcm.words);
        if (count != 0)
            $readmemh(packet, sources, 0, count*SLOT_BYTES-1);

        repeat (3) @(negedge clk);
        rst = 0;
        if (count != 0) begin
            stage_frame(0, count == 1 ? 1 : count/2);
            if (!race)
                commit_frame();
        end
        if (count > 1) begin
            stage_frame(count/2, count - count/2);
            commit_frame();
        end

        fd = $fopen(trace_path, "w");
        request_fd = $fopen(requests, "w");
        release_fd = $fopen(releases, "w");
        if (!fd || !request_fd || !release_fd) $fatal(1, "cannot write workload traces");
        $fwrite(fd, "order,pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");
        cpu_rst = 0;
        if (race) begin
            // Present the first commit on the edge that would otherwise
            // capture the empty release token inside the core.
            wait (cpu.cpu_pipeline_i.release_ex && !cpu.cpu_pipeline_i.serial_wait);
            @(negedge clk);
            commit_valid = 1;
            #1;
            if (!pkt_release_valid || !pkt_release_ready || !commit_ready || pkt_context.valid)
                $fatal(1, "empty POP did not order concurrently with publication");
        end
        expected_releases = count + int'(race);
        done = 0;
        while (!done) begin
            @(posedge clk);
            if (halted) $fatal(1, "owned ELF fault %0d pc=%h", fault_code, fault_pc);
            if (trace.valid) begin
                $fwrite(fd, "%0d,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                        trace.order, trace.pc, trace.inst, trace.reg_write ? trace.rd : 0, trace.rd_data,
                        trace.mem_addr, trace.mem_rmask, trace.mem_wmask, trace.mem_write_data,
                        trace.mem_read_data, trace.pkt_pop);
                if (trace.pc == exit_pc) begin
                    if (trace.inst != 32'h0000006f || cpu.cpu_pipeline_i.regfile.data[10] != unsigned'(expected_status))
                        $fatal(1, "unexpected owned ELF exit");
                    done = 1;
                end
            end
            @(negedge clk);
            commit_valid = 0;
        end
        if (occupancy != 0 || resumed_releases != expected_releases || !alloc_ready)
            $fatal(1, "owned firmware leaked frame or release");
        $fclose(fd);
        $fclose(request_fd);
        $fclose(release_fd);
        state_fd = $fopen(state_path, "w");
        $fwrite(state_fd, "%0d %08x %08x %08x %0d %0d\n",
                fault_code, fault_pc, fault_inst, fault_value, pkt_read_fault, pkt_status);
        $fclose(state_fd);
        if ($value$plusargs("DUMP=%s", dump))
            $writememh(dump, cpu.dtcm.words);
        $display("PASS owned CPU releases=%0d", resumed_releases);
        $finish;
    end

    initial begin
        repeat (200000) @(posedge clk);
        $fatal(1, "owned workload timeout");
    end
endmodule
