module tb_nettsend_mmio;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;

    logic clk, rst;
    initial clk = 0;
    always #5 clk = ~clk;

    logic [31:0] mmio_addr, mmio_wdata, mmio_rdata;
    logic [3:0] mmio_rmask, mmio_wmask;
    logic mmio_resp, mmio_error;
    message_context_t pkt_context;
    pkt_fault_t pkt_read_fault;
    logic occupied_release, read_fault_event;
    logic [15:0] occupancy, tx_occupancy;
    send_reason_t send_reason;
    logic [63:0] send_successes, send_rejections;
    logic tx_complete;
    logic configured, armed, session_closed, resync_ready;
    logic [31:0] epoch, feed_fault;
    rx_stats_t capture_stats;
    feed_stats_t feed_stats;
    logic arm, disarm, apply_config;
    ticket_staging_t ticket_staging;
    int checks, arm_count, disarm_count, apply_count;

    nettsend_mmio dut (.*);

    always @(posedge clk) begin
        if (rst) begin
            arm_count = 0;
            disarm_count = 0;
            apply_count = 0;
            if (mmio_resp || mmio_error || arm || disarm || apply_config)
                $fatal(1, "MMIO effect escaped reset");
        end else begin
            if (arm) arm_count++;
            if (disarm) disarm_count++;
            if (apply_config) apply_count++;
        end
    end

    task automatic begin_access(input logic [31:0] offset, input logic [3:0] read_lanes,
                                input logic [3:0] write_lanes, input logic [31:0] data);
        mmio_addr = NETTSEND_MMIO_BASE + offset;
        mmio_rmask = read_lanes;
        mmio_wmask = write_lanes;
        mmio_wdata = data;
        #1;
        if (mmio_resp) $fatal(1, "MMIO response was combinational");
        @(negedge clk);
    endtask

    task automatic access_reg(input logic [31:0] offset, input logic [3:0] read_lanes,
                              input logic [3:0] write_lanes, input logic [31:0] data,
                              input logic [31:0] expected_data, input bit expected_error);
        begin_access(offset, read_lanes, write_lanes, data);
        if (!mmio_resp || mmio_error != expected_error || mmio_rdata != expected_data)
            $fatal(1, "offset=%h resp=%b error=%b/%b data=%h/%h", offset, mmio_resp, mmio_error,
                    expected_error, mmio_rdata, expected_data);
        // The request stays on the bus until the response edge, just as in MEM.
        @(negedge clk);
        mmio_rmask = 0;
        mmio_wmask = 0;
        if (mmio_resp || mmio_error || arm || disarm || apply_config)
            $fatal(1, "MMIO completion replayed");
        checks++;
    endtask

    task automatic rd(input logic [31:0] offset, data);
        access_reg(offset, 4'hf, 0, 0, data, 0);
    endtask

    task automatic wr(input logic [31:0] offset, data, input bit error = 0);
        access_reg(offset, 0, 4'hf, data, 0, error);
    endtask

    initial begin
        rst = 1;
        mmio_rmask = 0;
        mmio_wmask = 0;
        pkt_context = '0;
        pkt_read_fault = NETTSEND_READ_OK;
        occupied_release = 0;
        read_fault_event = 0;
        occupancy = 0;
        tx_occupancy = 0;
        send_reason = NETTSEND_SEND_OK;
        send_successes = 0;
        send_rejections = 0;
        tx_complete = 0;
        configured = 0;
        armed = 0;
        session_closed = 0;
        resync_ready = 0;
        epoch = 0;
        feed_fault = 0;
        capture_stats = '0;
        feed_stats = '0;
        checks = 0;
        repeat (2) @(negedge clk);
        rst = 0;

        rd(NETTSEND_REG_ISA_VERSION, 1);
        for (int addr = 4; addr <= 32'h30; addr += 4) rd(32'(addr), 0);
        rd(NETTSEND_REG_CONTROL, 0);
        rd(NETTSEND_REG_FEED_FAULT, 0);
        for (int addr = 32'h304; addr <= 32'h364; addr += 4) rd(32'(addr), 0);

        pkt_context.valid = 1;
        pkt_context.descriptor.message_length = 16'd36;
        pkt_context.descriptor.message_type = 8'h41;
        pkt_context.descriptor.stock_locate = 16'h12f3;
        pkt_context.descriptor.feed_sequence = 64'h9a87_6543_21fe_dcba;
        pkt_context.descriptor.ingress_timestamp = 64'h39db_ece2_21f3_5594;
        pkt_context.descriptor.symbol = 64'h2020_2041_4850_4c41;
        pkt_read_fault = NETTSEND_READ_BOUNDS;
        armed = 1;
        epoch = 32'h1002_0304;
        feed_fault = NETTSEND_FEED_FAULT_OVERLAP;
        occupancy = 16'd14;
        tx_occupancy = 16'd3;
        send_reason = NETTSEND_SEND_DUPLICATE;
        rd(NETTSEND_REG_STATUS, 32'hf);
        rd(NETTSEND_REG_MESSAGE_LENGTH, 36);
        rd(NETTSEND_REG_MESSAGE_TYPE_LOCATE, 32'h12f3_0041);
        rd(NETTSEND_REG_SEQUENCE_LO, 32'h21fe_dcba);
        rd(NETTSEND_REG_SEQUENCE_HI, 32'h9a87_6543);
        rd(NETTSEND_REG_EPOCH, epoch);
        rd(NETTSEND_REG_INGRESS_TIMESTAMP_LO, 32'h21f3_5594);
        rd(NETTSEND_REG_INGRESS_TIMESTAMP_HI, 32'h39db_ece2);
        rd(NETTSEND_REG_SYMBOL_LO, 32'h4850_4c41);
        rd(NETTSEND_REG_SYMBOL_HI, 32'h2020_2041);
        rd(NETTSEND_REG_SEND_REASON, 5);
        rd(NETTSEND_REG_QUEUE_OCCUPANCY, 32'h0003_000e);
        rd(NETTSEND_REG_CONTROL, 1);
        rd(NETTSEND_REG_FEED_FAULT, NETTSEND_FEED_FAULT_OVERLAP);
        wr(NETTSEND_REG_CONTROL, 0);
        armed = 0;
        wr(NETTSEND_REG_CONTROL, 1, 1);
        resync_ready = 1;
        wr(NETTSEND_REG_RESYNC, 1, 1);
        occupancy = 0;
        tx_occupancy = 0;
        pkt_context.valid = 0;
        pkt_read_fault = NETTSEND_READ_OK;
        rd(NETTSEND_REG_STATUS, NETTSEND_STATUS_FEED_FAULT);
        rd(NETTSEND_REG_MESSAGE_TYPE_LOCATE, 0);

        wr(NETTSEND_REG_TICKET_SIDE, 1);
        wr(NETTSEND_REG_TICKET_PRICE, 32'h89ab_cdef);
        wr(NETTSEND_REG_TICKET_QUANTITY, 32'h7654_3210);
        wr(NETTSEND_REG_TICKET_SIDE, 3, 1);
        wr(NETTSEND_REG_CONTROL, 2, 1);
        wr(NETTSEND_REG_RESYNC, 0, 1);
        wr(NETTSEND_REG_ISA_VERSION, 1, 1);
        wr(NETTSEND_REG_TELEM_RX_FRAMES_LO, 1, 1);
        access_reg(NETTSEND_REG_TICKET_PRICE, 0, 4'h3, 0, 0, 1);
        access_reg(NETTSEND_REG_TICKET_PRICE, 4'hf, 4'hf, 0, 0, 1);
        access_reg(NETTSEND_REG_TICKET_PRICE + 1, 4'hf, 0, 0, 0, 1);
        access_reg(NETTSEND_REG_STATUS, 4'h1, 0, 0, 0, 1);
        access_reg(NETTSEND_REG_RESYNC, 4'hf, 0, 0, 0, 1);
        access_reg(32'h368, 4'hf, 0, 0, 0, 1);
        access_reg(NETTSEND_MMIO_SIZE, 4'hf, 0, 0, 0, 1);
        rd(NETTSEND_REG_TICKET_SIDE, 1);
        rd(NETTSEND_REG_TICKET_PRICE, 32'h89ab_cdef);
        rd(NETTSEND_REG_TICKET_QUANTITY, 32'h7654_3210);
        wr(NETTSEND_REG_RESYNC, 1);
        rd(NETTSEND_REG_TICKET_SIDE, 0);
        rd(NETTSEND_REG_TICKET_PRICE, 0);
        rd(NETTSEND_REG_TICKET_QUANTITY, 0);
        feed_fault = 0;
        configured = 1;
        session_closed = 1;
        wr(NETTSEND_REG_CONTROL, 1, 1);
        session_closed = 0;
        wr(NETTSEND_REG_CONTROL, 1);
        if (arm_count != 1 || disarm_count != 1 || apply_count != 1)
            $fatal(1, "side effects of valid or rejected control commands differed");

        capture_stats.frames = 64'h0000_0001_ffff_ffff;
        capture_stats.invalid_frames = 64'd2;
        feed_stats.invalid_frames = 64'd4;
        feed_stats.accepted_frames = 64'h9876_5432_1054_3210;
        feed_stats.overflow = 64'd7;
        feed_stats.messages_filtered = 64'd11;
        feed_stats.gaps = 64'hffff_ffff_ffff_fffe;
        feed_stats.overlaps = 64'd3;
        send_successes = 64'hfedc_ba98_7654_3210;
        send_rejections = 64'd4;
        occupied_release = 1;
        read_fault_event = 1;
        repeat (2) @(negedge clk);
        occupied_release = 0;
        read_fault_event = 0;
        rd(NETTSEND_REG_TELEM_RX_FRAMES_LO, 32'hffff_ffff);
        capture_stats.frames++;
        feed_stats.accepted_frames = 64'd3;
        occupancy = 16'd16;
        tx_occupancy = 16'd7;
        send_rejections = 64'd5;
        tx_complete = 1;
        occupied_release = 1;
        @(negedge clk);
        tx_complete = 0;
        occupied_release = 0;
        rd(NETTSEND_REG_TELEM_RX_FRAMES_HI, 1);
        rd(NETTSEND_REG_TELEM_ACCEPTED_FRAMES_LO, 32'h1054_3210);
        rd(NETTSEND_REG_TELEM_ACCEPTED_FRAMES_HI, 32'h9876_5432);
        rd(NETTSEND_REG_TELEM_MALFORMED_FRAMES_LO, 6);
        rd(NETTSEND_REG_TELEM_RX_OVERFLOW_LO, 7);
        rd(NETTSEND_REG_TELEM_FILTERED_MESSAGES_LO, 11);
        rd(NETTSEND_REG_TELEM_SEQUENCE_FAULTS_LO, 32'hffff_ffff);
        rd(NETTSEND_REG_TELEM_SEQUENCE_FAULTS_HI, 32'hffff_ffff);
        rd(NETTSEND_REG_TELEM_RELEASED_MESSAGES_LO, 2);
        rd(NETTSEND_REG_TELEM_READ_FAULTS_LO, 2);
        rd(NETTSEND_REG_TELEM_SEND_SUCCESSES_LO, 32'h7654_3210);
        rd(NETTSEND_REG_TELEM_SEND_SUCCESSES_HI, 32'hfedc_ba98);
        rd(NETTSEND_REG_TELEM_SEND_REJECTIONS_LO, 4);
        rd(NETTSEND_REG_TELEM_TX_PACKETS_LO, 0);
        rd(NETTSEND_REG_TELEM_RX_QUEUE_HIGH_WATER_LO, 14);
        rd(NETTSEND_REG_TELEM_TX_QUEUE_HIGH_WATER_LO, 3);
        rd(NETTSEND_REG_TELEM_RX_FRAMES_LO, 0);
        rd(NETTSEND_REG_TELEM_RX_FRAMES_HI, 2);
        rd(NETTSEND_REG_TELEM_ACCEPTED_FRAMES_LO, 3);
        rd(NETTSEND_REG_TELEM_RELEASED_MESSAGES_LO, 3);
        rd(NETTSEND_REG_TELEM_RX_QUEUE_HIGH_WATER_LO, 16);
        rd(NETTSEND_REG_TELEM_TX_QUEUE_HIGH_WATER_LO, 7);
        rd(NETTSEND_REG_TELEM_SEND_REJECTIONS_LO, 5);
        rd(NETTSEND_REG_TELEM_TX_PACKETS_LO, 1);

        begin_access(NETTSEND_REG_TICKET_PRICE, 0, 4'hf, 123);
        if (!mmio_resp || ticket_staging.price != 0) $fatal(1, "write took effect before response edge");
        rst = 1;
        mmio_wmask = 0;
        @(negedge clk);
        rst = 0;
        rd(NETTSEND_REG_TICKET_PRICE, 0);
        rd(NETTSEND_REG_TELEM_RX_FRAMES_HI, 0);
        $display("PASS MMIO register, command and snapshot checks=%0d", checks);
        $finish;
    end
endmodule
