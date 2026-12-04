module tb_tx_command_queue
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
#(
    parameter int DEPTH = NETTSEND_TX_COMMAND_DEPTH,
    parameter bit NEAR_ID = 0
);
    localparam logic [63:0] INITIAL_ID = NEAR_ID ? 64'hffff_ffff_ffff_fffe : 64'd1;
    localparam logic [63:0] BASE_SEQ = 64'h1234_5678_ffff_fff0;
    localparam logic [63:0] SYMBOL = 64'h2020204148504c41;
    logic clk, rst;
    initial clk = 0;
    always #5 clk = ~clk;
    logic tx_permitted, send_valid, send_ready, send_rsp_valid, send_rsp_ready, ticket_id_exhausted;
    logic [31:0] epoch;
    message_context_t pkt_context;
    pkt_fault_t pkt_read_fault;
    feed_symbol_t active_symbols [2];
    send_request_t send_req;
    send_response_t send_rsp;
    send_reason_t send_reason;
    logic [63:0] send_successes, send_rejections;
    logic tx_valid, tx_ready;
    ticket_command_t tx_command, expected[$];
    logic [15:0] tx_occupancy;

    int seed, launches, attempts, phase_launches;
    logic [63:0] next_expected_id, accepted, rejected;
    logic [31:0] rng;

    tx_command_queue #(.DEPTH(DEPTH), .SYMBOL_COUNT(2), .FIRST_TICKET_ID(INITIAL_ID)) dut (.*);

    task automatic require(input bit passes, input string description);
        if (!passes) $fatal(1, "depth=%0d seed=%0d attempt=%0d: %s", DEPTH, seed, attempts, description);
    endtask

    always @(posedge clk) begin
        ticket_command_t old;
        if (rst) begin
            expected.delete();
            require(!send_ready && !send_rsp_valid && !tx_valid, "handshake escaped reset");
        end else if (tx_valid && tx_ready) begin
            require(expected.size() > 0, "unplanned transmit launch");
            old = expected.pop_front();
            require(tx_command === old, "launch payload changed or FIFO order was wrong");
            launches++;
        end
    end

    function automatic logic [31:0] random_word();
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        return rng;
    endfunction

    task automatic context_for(input logic [63:0] seq, input logic [15:0] locate = 12);
        pkt_context.valid = 1;
        pkt_context.context_generation = seq ^ 64'hfedc_1000_3456_0000;
        pkt_context.descriptor.epoch = epoch;
        pkt_context.descriptor.feed_sequence = seq;
        pkt_context.descriptor.stock_locate = locate;
        pkt_context.descriptor.symbol = SYMBOL;
        pkt_context.descriptor.ingress_timestamp = seq + 64'h5577_1122_8472_0000;
        pkt_read_fault = NETTSEND_READ_OK;
        send_req.context_generation = pkt_context.context_generation;
        send_req.staging = '{side: NETTSEND_SIDE_BUY, price: 32'd105000, quantity: 32'd150};
    endtask

    task automatic issue(input send_reason_t reason);
        ticket_command_t proposal;
        logic [63:0] generation;
        generation = send_req.context_generation;
        proposal = '{epoch: pkt_context.descriptor.epoch, trigger_sequence: pkt_context.descriptor.feed_sequence,
                     ticket_id: next_expected_id, symbol: pkt_context.descriptor.symbol,
                     ingress_timestamp: pkt_context.descriptor.ingress_timestamp, staging: send_req.staging};
        send_valid = 1;
        #1;
        require(send_ready && !send_rsp_valid, "SEND acceptance depended on queue space or completed combinationally");
        @(negedge clk);
        send_valid = 0;
        attempts++;
        if (reason == NETTSEND_SEND_OK) begin
            expected.push_back(proposal);
            next_expected_id++;
            accepted++;
        end else rejected++;
        require(send_rsp_valid && !send_ready && send_rsp.context_generation == generation &&
                send_rsp.success == (reason == NETTSEND_SEND_OK) && send_rsp.reason == reason &&
                send_reason == reason && send_successes == accepted && send_rejections == rejected,
                $sformatf("expected reason %0d, observed %0d", reason, send_rsp.reason));
    endtask

    task automatic consume(input int delay_cycles);
        send_response_t saved;
        saved = send_rsp;
        repeat (delay_cycles) begin
            @(negedge clk);
            require(send_rsp_valid && !send_ready && send_rsp == saved, "unstable held SEND response");
        end
        send_rsp_ready = 1;
        @(negedge clk);
        send_rsp_ready = 0;
        require(!send_rsp_valid && tx_occupancy == 16'(expected.size()), "response replayed or occupancy differed");
    endtask

    task automatic check_attempt(input send_reason_t reason, input int delay_cycles = 1);
        issue(reason);
        consume(delay_cycles);
    endtask

    task automatic drain();
        tx_ready = 1;
        repeat (expected.size()) @(negedge clk);
        tx_ready = 0;
        require(expected.size() == 0 && tx_occupancy == 0 && !tx_valid, "drain did not empty the queue");
    endtask

    task automatic reset_all();
        rst = 1;
        repeat (2) @(negedge clk);
        accepted = 0;
        rejected = 0;
        next_expected_id = INITIAL_ID;
        rst = 0;
        require(tx_occupancy == 0 && send_successes == 0 && send_rejections == 0 &&
                send_reason == NETTSEND_SEND_OK && !ticket_id_exhausted, "reset left TX state");
    endtask

    task automatic directed();
        context_for(BASE_SEQ);
        tx_permitted = 0;
        pkt_context.valid = 0;
        send_req.staging.price = 0;
        check_attempt(NETTSEND_SEND_DISARMED);
        tx_permitted = 1;
        check_attempt(NETTSEND_SEND_BAD_CONTEXT);
        context_for(BASE_SEQ);
        send_req.context_generation ^= 64'h100000000;
        check_attempt(NETTSEND_SEND_BAD_CONTEXT);
        context_for(BASE_SEQ);
        pkt_context.descriptor.epoch--;
        check_attempt(NETTSEND_SEND_BAD_CONTEXT);
        context_for(BASE_SEQ);
        pkt_read_fault = NETTSEND_READ_BOUNDS;
        send_req.staging.quantity = 0;
        check_attempt(NETTSEND_SEND_BAD_CONTEXT);
        context_for(BASE_SEQ);
        send_req.staging.quantity = 151;
        check_attempt(NETTSEND_SEND_LIMITS);
        context_for(BASE_SEQ, 500);
        check_attempt(NETTSEND_SEND_LIMITS);
        context_for(BASE_SEQ, 89);
        check_attempt(NETTSEND_SEND_LIMITS);
        context_for(BASE_SEQ, 500);
        send_req.staging = '{side: NETTSEND_SIDE_SELL, price: 32'd90000, quantity: 32'd40};
        issue(NETTSEND_SEND_OK);
        // Mutate both sources while the response and the queued head are held.
        context_for(BASE_SEQ + 1);
        send_req.staging.price = 1;
        consume(4);

        for (int i = 1; i < DEPTH; i++) begin
            context_for(BASE_SEQ + 64'(i));
            check_attempt(NETTSEND_SEND_OK);
        end
        context_for(BASE_SEQ);
        send_req.staging.price = 0;
        check_attempt(NETTSEND_SEND_LIMITS);
        context_for(BASE_SEQ);
        check_attempt(NETTSEND_SEND_DUPLICATE);
        context_for(BASE_SEQ + 64'(DEPTH));
        check_attempt(NETTSEND_SEND_FULL, 5);
        tx_ready = 1;
        issue(NETTSEND_SEND_OK);
        tx_ready = 0;
        require(tx_occupancy == 16'(DEPTH), "simultaneous full dequeue and enqueue lost capacity");
        consume(2);
        drain();

        context_for(BASE_SEQ + 64'(DEPTH + 1));
        issue(NETTSEND_SEND_OK);
        phase_launches = launches;
        tx_ready = 1;
        tx_permitted = 0;
        #1;
        require(!tx_valid, "disarming allowed a simultaneous launch");
        @(negedge clk);
        expected.delete();
        require(launches == phase_launches, "disarmed command launched");
        tx_ready = 0;
        consume(2);
        tx_permitted = 1;
        check_attempt(NETTSEND_SEND_DUPLICATE);

        context_for(BASE_SEQ + 64'(DEPTH + 2));
        check_attempt(NETTSEND_SEND_OK);
        epoch++;
        tx_ready = 1;
        #1;
        require(!tx_valid, "old-epoch command remained launchable");
        @(negedge clk);
        expected.delete();
        tx_ready = 0;
        require(tx_occupancy == 0, "old epoch did not flush");
        context_for(BASE_SEQ);
        check_attempt(NETTSEND_SEND_OK);
        drain();
    endtask

    task automatic randomized();
        logic [31:0] choice;
        send_reason_t outcome;
        for (int i = 1; i <= 192; i++) begin
            choice = random_word();
            context_for(BASE_SEQ + 64'(i));
            if (choice[3:2] == 0) send_req.staging.quantity = 0;
            else send_req.staging.quantity = 32'(choice[15:9]) + 32'd1;
            send_req.staging.price = 32'(choice[31:16]) + 32'd1;
            tx_ready = choice[1:0] == 0;
            if (send_req.staging.quantity == 0) outcome = NETTSEND_SEND_LIMITS;
            else if (expected.size() == DEPTH && !tx_ready) outcome = NETTSEND_SEND_FULL;
            else outcome = NETTSEND_SEND_OK;
            check_attempt(outcome, int'(choice[8:6]));
        end
        drain();
    endtask

    initial begin
        seed = 2;
        void'($value$plusargs("SEED=%d", seed));
        rng = 32'(seed);
        launches = 0;
        attempts = 0;
        tx_ready = 0;
        tx_permitted = 1;
        send_valid = 0;
        send_rsp_ready = 0;
        epoch = 32'hf11e_abcd;
        active_symbols[0] = '{enabled: 1'b1, locate: 16'd12, symbol: SYMBOL,
                              max_ticket_price: 32'd105000, max_ticket_quantity: 32'd150};
        active_symbols[1] = '{enabled: 1'b1, locate: 16'd500, symbol: SYMBOL,
                              max_ticket_price: 32'd90000, max_ticket_quantity: 32'd40};
        reset_all();
        if (NEAR_ID) begin
            context_for(BASE_SEQ);
            check_attempt(NETTSEND_SEND_OK);
            check_attempt(NETTSEND_SEND_DUPLICATE);
            context_for(BASE_SEQ + 1);
            tx_ready = 1;
            issue(NETTSEND_SEND_DISARMED);
            expected.delete();
            require(ticket_id_exhausted && tx_occupancy == 0 && launches == 0, "ticket exhaustion wrapped or allowed launch");
            consume(3);
            reset_all();
            $display("PASS TX ticket ID exhaustion");
        end else begin
            directed();
            randomized();
            context_for(BASE_SEQ + 193);
            issue(NETTSEND_SEND_OK);
            reset_all();
            $display("PASS TX queue depth=%0d seed=%0d attempts=%0d launches=%0d", DEPTH, seed, attempts, launches);
        end
        $finish;
    end
endmodule
