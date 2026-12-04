module tb_tx_serializer
    import nettsend_v1_pkg::*;
    import tx_pkg::*;
#(
    parameter int DATA_BYTES = 16,
    parameter bit ALT_NETWORK = 0
);
    localparam tx_network_config_t ALTERNATE = '{
        source_mac: 48'h02ab_0123_45de, destination_mac: 48'h06ff_1020_ee76,
        source_ip: 32'hc633_64fa, destination_ip: 32'hcb00_71c7,
        source_port: 16'd65530, destination_port: 16'd32769, ttl: 8'd31
    };
    logic clk, rst;
    initial clk = 0;
    always #5 clk = ~clk;
    logic [63:0] timestamp;
    always_ff @(posedge clk)
        timestamp <= rst ? 64'hcef9_213b_ffff_fff0 : timestamp + 64'd1;

    logic tx_permitted, tx_valid, tx_ready;
    logic [31:0] epoch;
    ticket_command_t tx_command, tx_launch_command;
    logic m_valid, m_ready, m_sop, m_eop, tx_busy, tx_launch, tx_complete;
    logic [8*DATA_BYTES-1:0] m_data;
    logic [DATA_BYTES-1:0] m_keep;
    logic [63:0] tx_launch_timestamp;

    int seed, log_fd, launch_count, complete_count, held_beats, filled;
    logic [63:0] frame_id;
    logic [7:0] frame_bytes [TX_FRAME_BYTES];
    logic [31:0] rng;

    tx_serializer #(.DATA_BYTES(DATA_BYTES), .NETWORK(ALT_NETWORK ? ALTERNATE : NETTSEND_TX_LAB)) dut (.*);

    task automatic require(input bit passes, input string message);
        if (!passes) $fatal(1, "bytes=%0d seed=%0d launches=%0d: %s", DATA_BYTES, seed, launch_count, message);
    endtask

    function automatic logic [31:0] rand_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    always @(posedge clk) begin
        if (rst) begin
            filled = 0;
            require(!m_valid && !tx_ready && !tx_launch && !tx_complete, "TX event during reset");
        end else begin
            require(tx_launch == (m_valid && m_ready && m_sop) && tx_ready == tx_launch,
                    "queue acceptance and accepted SOP differ");
            require(tx_complete == (m_valid && m_ready && m_eop), "TX completion was out of phase");
            if (m_valid && !m_ready) held_beats++;
            if (tx_launch) begin
                require(tx_valid && tx_permitted && tx_command.epoch == epoch &&
                        tx_launch_command == tx_command && tx_launch_timestamp == timestamp,
                        "launch metadata did not match the accepted command and clock");
                frame_id = tx_launch_command.ticket_id;
                launch_count++;
                $fwrite(log_fd, "L %h %h\n", frame_id, tx_launch_timestamp);
            end
            if (m_valid && m_ready) begin
                require(m_sop == (filled == 0), "SOP appeared inside a frame");
                for (int lane = 0; lane < DATA_BYTES; lane++) begin
                    require(m_keep[lane] == (filled < TX_FRAME_BYTES), "wrong mask on TX beat");
                    if (m_keep[lane]) begin
                        frame_bytes[filled] = m_data[8*lane +: 8];
                        filled++;
                    end else require(m_data[8*lane +: 8] == 0, "padding byte in an inactive lane");
                end
                require(m_eop == (filled == TX_FRAME_BYTES), "EOP used the wrong byte length");
                if (tx_complete) begin
                    $fwrite(log_fd, "T %h ", frame_id);
                    foreach (frame_bytes[i]) $fwrite(log_fd, "%02x", frame_bytes[i]);
                    $fwrite(log_fd, "\n");
                    filled = 0;
                    complete_count++;
                end
            end
        end
    end

    task automatic reset_link();
        rst = 1;
        tx_valid = 0;
        m_ready = 0;
        repeat (2) @(negedge clk);
        require(!m_valid && !tx_busy && !tx_ready, "reset left an in-flight frame");
        rst = 0;
    endtask

    task automatic wait_prepared();
        for (int i = 0; i < 20; i++) begin
            #1;
            if (dut.frame_candidate) return;
            @(negedge clk);
        end
        $fatal(1, "serializer did not prepare the ticket");
    endtask

    // Mode 0 sends normally. 1 disarms before SOP, 2 changes epoch during
    // preparation, and 5 resets a candidate waiting for SOP. Modes 3, 4 and 6
    // exercise the corresponding changes after SOP on multibeat widths.
    task automatic play(input int mode, input ticket_command_t command);
        int previous_launches, previous_frames, cycles;
        previous_launches = launch_count;
        previous_frames = complete_count;
        tx_permitted = 1;
        epoch = command.epoch;
        tx_command = command;
        tx_valid = 1;
        m_ready = 0;

        if (mode == 2) begin
            repeat (2) @(negedge clk);
            require(tx_busy && !dut.frame_candidate, "epoch change missed checksum preparation");
            epoch++;
        end else begin
            wait_prepared();
            @(negedge clk);
            repeat (2 + int'(rand_word() % 5)) begin
                require(tx_busy && !tx_launch && !m_valid, "candidate launched without SOP credit");
                @(negedge clk);
            end
        end
        if (mode == 5) begin
            reset_link();
            require(launch_count == previous_launches && complete_count == previous_frames, "reset launched a candidate");
            return;
        end
        if (mode == 1) tx_permitted = 0;
        m_ready = 1;
        @(negedge clk);
        tx_valid = 0;
        if (mode == 1 || mode == 2) begin
            require(!tx_busy && !m_valid && launch_count == previous_launches &&
                    complete_count == previous_frames, "invalidated candidate escaped");
            return;
        end

        require(launch_count == previous_launches + 1, "authorized ticket did not launch");
        tx_command = '1;  // Subsequent beats must use the snapshot.
        if (mode == 6) begin
            require(tx_busy && complete_count == previous_frames, "reset missed the active frame");
            reset_link();
            return;
        end
        if (mode == 3 || mode == 4) begin
            require(tx_busy, "control change missed the active frame");
            if (mode == 3) tx_permitted = 0;
            if (mode == 4) epoch++;
            m_ready = 0;
            repeat (5) @(negedge clk);
        end
        cycles = 0;
        while (tx_busy) begin
            m_ready = (rand_word() & 3) != 0;
            @(negedge clk);
            cycles++;
            require(cycles < 1000, "launched frame did not complete");
        end
        m_ready = 0;
        require(complete_count == previous_frames + 1, "launched frame completed the wrong number of times");
    endtask

    initial begin : stimulus
        string source_path, log_path;
        int file_handle, mode, status;
        ticket_command_t command;
        logic [63:0] ticket_id, sequence_no, symbol, ingress;
        logic [31:0] frame_epoch, price, quantity;
        logic side;
        if (!$value$plusargs("FIXTURE=%s", source_path) || !$value$plusargs("WIRE=%s", log_path) ||
            !$value$plusargs("SEED=%d", seed)) $fatal(1, "missing TX serializer test input");
        file_handle = $fopen(source_path, "r");
        log_fd = $fopen(log_path, "w");
        if (file_handle == 0 || log_fd == 0) $fatal(1, "could not open serializer evidence");
        launch_count = 0;
        complete_count = 0;
        held_beats = 0;
        rng = 32'(seed);
        tx_permitted = 0;
        reset_link();
        status = $fscanf(file_handle, "%d %h %h %h %h %h %h %h %h",
                         mode, ticket_id, sequence_no, frame_epoch, symbol, ingress, side, price, quantity);
        while (status == 9) begin
            command = '{ticket_id: ticket_id, trigger_sequence: sequence_no, epoch: frame_epoch,
                symbol: symbol, ingress_timestamp: ingress,
                staging: '{side: ticket_side_t'(side), price: price, quantity: quantity}};
            play(mode, command);
            status = $fscanf(file_handle, "%d %h %h %h %h %h %h %h %h",
                             mode, ticket_id, sequence_no, frame_epoch, symbol, ingress, side, price, quantity);
        end
        require(status == -1 && !tx_busy && (DATA_BYTES >= TX_FRAME_BYTES || held_beats > 0), "incomplete exercise");
        $fclose(file_handle);
        $fclose(log_fd);
        $display("PASS TX stream bytes=%0d seed=%0d launches=%0d packets=%0d held=%0d",
                 DATA_BYTES, seed, launch_count, complete_count, held_beats);
        $finish;
    end
endmodule
