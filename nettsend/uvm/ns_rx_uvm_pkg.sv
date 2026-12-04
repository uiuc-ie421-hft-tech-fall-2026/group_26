package ns_rx_uvm_pkg;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    import rx_pkg::*;
    `include "uvm_macros.svh"
    `uvm_analysis_imp_decl(_rx_expected)
    `uvm_analysis_imp_decl(_rx_observed)

    typedef enum logic [1:0] {RX_VALID, RX_UNSUPPORTED, RX_FOREIGN, RX_BAD_CHECKSUM} ns_rx_kind_t;
    typedef struct packed {
        logic [63:0] sequence_number;
        logic [31:0] epoch;
        logic [15:0] locate;
        logic [15:0] message_offset;
        logic [63:0] symbol;
    } ns_rx_expected_descriptor_t;

    class ns_rx_frame_item extends uvm_sequence_item;
        rand int unsigned message_count;
        rand int unsigned locate[3];
        rand ns_rx_kind_t kind;
        rand bit [63:0] first_sequence;
        byte unsigned frame_bytes[];
        bit completed;

        constraint legal_frame {
            message_count inside {[1:3]};
            foreach (locate[i]) locate[i] inside {12, 500, 999};
        }

        `uvm_object_utils(ns_rx_frame_item)
        function new(string name = "ns_rx_frame_item"); super.new(name); endfunction

        function void choose(int unsigned seed, logic [63:0] sequence_value,
                             int signed forced_kind = -1);
            int unsigned rng;
            rng = seed;
            rng = rng * 32'd1664525 + 32'd1013904223;
            message_count = 1 + (rng % 3);
            if (forced_kind >= 0) kind = ns_rx_kind_t'(forced_kind);
            else begin
                case ((rng >> 8) % 6)
                    0, 1, 2, 3: kind = RX_VALID;
                    4: kind = RX_UNSUPPORTED;
                    default: kind = RX_FOREIGN;
                endcase
            end
            first_sequence = sequence_value;
            foreach (locate[i]) begin
                rng = rng * 32'd1664525 + 32'd1013904223;
                case (rng % 3)
                    0: locate[i] = 12;
                    1: locate[i] = 500;
                    default: locate[i] = 999;
                endcase
            end
            if (forced_kind == int'(RX_BAD_CHECKSUM)) message_count = 1;
        endfunction

        function int unsigned admitted_count();
            int unsigned result;
            result = 0;
            foreach (locate[i])
                if (i < message_count && locate[i] inside {12, 500}) result++;
            return result;
        endfunction
    endclass

    class ns_rx_observation extends uvm_sequence_item;
        logic rst, configured, armed, session_closed, rx_busy, tx_permitted, arm, disarm;
        logic [31:0] epoch, feed_fault;
        logic [63:0] expected_sequence;
        rx_stats_t capture_stats;
        feed_stats_t feed_stats;
        message_context_t context_value;
        logic [15:0] occupancy;
        logic stream_stalled;
        logic stream_frame_end;
        `uvm_object_utils(ns_rx_observation)
        function new(string name = "ns_rx_observation"); super.new(name); endfunction
    endclass

    class ns_rx_sequencer extends uvm_sequencer #(ns_rx_frame_item);
        `uvm_component_utils(ns_rx_sequencer)
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
    endclass

    class ns_rx_driver extends uvm_driver #(ns_rx_frame_item);
        `uvm_component_utils(ns_rx_driver)
        virtual ns_rx_if vif;
        uvm_analysis_port #(ns_rx_frame_item) expected_ap;
        byte unsigned build_bytes[];

        function new(string name, uvm_component parent);
            super.new(name, parent); expected_ap = new("expected_ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_rx_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "RX driver requires ns_rx_if")
        endfunction

        function automatic void put16(int unsigned at, logic [15:0] value);
            build_bytes[at] = value[15:8]; build_bytes[at+1] = value[7:0];
        endfunction
        function automatic void put32(int unsigned at, logic [31:0] value);
            for (int i = 0; i < 4; i++) build_bytes[at+i] = value[31-8*i -: 8];
        endfunction
        function automatic void put64(int unsigned at, logic [63:0] value);
            for (int i = 0; i < 8; i++) build_bytes[at+i] = value[63-8*i -: 8];
        endfunction
        function automatic logic [15:0] ipv4_checksum(int unsigned at);
            logic [31:0] sum;
            sum = 0;
            for (int i = 0; i < 20; i += 2)
                sum += {build_bytes[at+i], build_bytes[at+i+1]};
            while (sum >> 16) sum = (sum & 32'hffff) + (sum >> 16);
            return ~16'(sum);
        endfunction

        function void build_frame(ns_rx_frame_item item);
            int unsigned udp_length, frame_length, message_at, ip_checksum;
            build_bytes = new[62 + 38*item.message_count];
            frame_length = build_bytes.size();
            udp_length = frame_length - 34;
            foreach (build_bytes[i]) build_bytes[i] = 0;
            // Ethernet header.
            build_bytes[0]=8'h01; build_bytes[1]=0; build_bytes[2]=8'h5e;
            build_bytes[3]=8'h01; build_bytes[4]=8'h02; build_bytes[5]=8'h03;
            build_bytes[6]=8'h02; build_bytes[11]=8'h01;
            put16(12, item.kind == RX_UNSUPPORTED ? 16'h86dd : 16'h0800);
            // Fixed IPv4 header; UDP checksum zero is permitted by the protocol.
            build_bytes[14]=8'h45;
            put16(16, 16'(frame_length-14));
            put16(20, 16'h4000);
            build_bytes[22]=8'd64; build_bytes[23]=8'd17;
            put32(26, item.kind == RX_FOREIGN ? 32'hc000_020b : 32'hc000_020a);
            put32(30, 32'hef01_0203);
            ip_checksum = ipv4_checksum(14);
            if (item.kind == RX_BAD_CHECKSUM) ip_checksum ^= 16'h0001;
            put16(24, 16'(ip_checksum));
            // UDP header and MoldUDP64 prefix.
            put16(34, item.kind == RX_FOREIGN ? 16'd16001 : 16'd16000);
            put16(36, 16'd17000);
            put16(38, 16'(udp_length));
            build_bytes[42]=8'h4e; build_bytes[43]=8'h45; build_bytes[44]=8'h54;
            build_bytes[45]=8'h54; build_bytes[46]=8'h53; build_bytes[47]=8'h45;
            build_bytes[48]=8'h4e; build_bytes[49]=8'h44; build_bytes[50]=8'h30;
            build_bytes[51]=8'h31;
            put64(52, item.first_sequence);
            put16(60, 16'(item.message_count));
            for (int m = 0; m < item.message_count; m++) begin
                message_at = 64 + 38*m;
                put16(62 + 38*m, 16'd36);
                build_bytes[message_at] = 8'h41;
                put16(message_at+1, 16'(item.locate[m]));
                put16(message_at+3, 16'd7);
                put64(message_at+11, 64'd99 + 64'(m));
                build_bytes[message_at+19] = 8'h42;
                put32(message_at+20, 32'd120);
                build_bytes[message_at+24]=8'h50; build_bytes[message_at+25]=8'h41;
                build_bytes[message_at+26]=8'h59; build_bytes[message_at+27]=8'h4c;
                build_bytes[message_at+28]=8'h4f; build_bytes[message_at+29]=8'h41;
                build_bytes[message_at+30]=8'h44; build_bytes[message_at+31]=8'h20;
                put32(message_at+32, 32'd104321);
            end
            item.frame_bytes = build_bytes;
        endfunction

        task automatic drive_item(ns_rx_frame_item item);
            int unsigned nbytes;
            build_frame(item);
            expected_ap.write(item);
            nbytes = item.frame_bytes.size();
            for (int unsigned offset = 0; offset < nbytes; offset += 16) begin
                @(negedge vif.clk);
                vif.s_valid = 1;
                vif.s_sop = offset == 0;
                vif.s_eop = offset + 16 >= nbytes;
                vif.s_mac_error = 0;
                vif.s_status = 32'(item.first_sequence[15:0]);
                vif.s_keep = '0;
                vif.s_data = '0;
                for (int lane = 0; lane < 16 && offset+lane < nbytes; lane++) begin
                    vif.s_keep[lane] = 1;
                    vif.s_data[8*lane +: 8] = item.frame_bytes[offset+lane];
                end
                #1;
                while (!vif.s_ready) begin
                    @(negedge vif.clk);
                    #1;
                end
                @(posedge vif.clk);
            end
            @(negedge vif.clk);
            vif.s_valid = 0; vif.s_sop = 0; vif.s_eop = 0; vif.s_keep = 0;
            for (int cycle = 0; cycle < 2000 && vif.rx_busy; cycle++) @(negedge vif.clk);
            if (vif.rx_busy) `uvm_fatal("RX_TIMEOUT", "parser did not finish processing frame")
            item.completed = 1;
            expected_ap.write(item);
            if (item.kind == RX_VALID) begin
                for (int unsigned m = 0; m < item.admitted_count(); m++) begin
                    int wait_cycles;
                    wait_cycles = 0;
                    while (!vif.pkt_context.valid && wait_cycles < 200) begin
                        @(negedge vif.clk); wait_cycles++;
                    end
                    if (!vif.pkt_context.valid) `uvm_fatal("RX_CONTEXT", "expected descriptor did not publish")
                    vif.pkt_release.context_generation = vif.pkt_context.context_generation;
                    vif.pkt_release_valid = 1;
                    #1;
                    if (!vif.pkt_release_ready || vif.release_stale)
                        `uvm_fatal("RX_RELEASE", "could not release published RX descriptor")
                    @(posedge vif.clk);
                    @(negedge vif.clk);
                    vif.pkt_release_valid = 0;
                end
            end
        endtask

        task run_phase(uvm_phase phase);
            ns_rx_frame_item item;
            vif.s_valid = 0; vif.s_data = 0; vif.s_keep = 0; vif.s_sop = 0; vif.s_eop = 0;
            vif.s_mac_error = 0; vif.s_status = 0;
            vif.cfg_valid = 0; vif.arm = 0; vif.disarm = 0; vif.ticket_id_exhausted = 0;
            vif.pkt_req_valid = 0; vif.pkt_rsp_ready = 1;
            vif.pkt_release_valid = 0; vif.pkt_release = '0;
            forever begin
                seq_item_port.get_next_item(item);
                drive_item(item);
                seq_item_port.item_done();
            end
        endtask
    endclass

    class ns_rx_monitor extends uvm_monitor;
        `uvm_component_utils(ns_rx_monitor)
        virtual ns_rx_if vif;
        uvm_analysis_port #(ns_rx_observation) ap;
        bit stalled;
        logic [178:0] held_beat;
        function new(string name, uvm_component parent);
            super.new(name, parent); ap = new("ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_rx_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "RX monitor requires ns_rx_if")
        endfunction
        task run_phase(uvm_phase phase);
            ns_rx_observation obs;
            forever begin
                @(posedge vif.clk);
                obs = ns_rx_observation::type_id::create("obs");
                obs.context_value = vif.pkt_context;
                obs.occupancy = vif.occupancy;
                #1;
                obs.rst = vif.rst; obs.configured = vif.configured; obs.armed = vif.armed;
                obs.session_closed = vif.session_closed; obs.rx_busy = vif.rx_busy;
                obs.tx_permitted = vif.tx_permitted; obs.arm = vif.arm; obs.disarm = vif.disarm;
                obs.epoch = vif.epoch;
                obs.feed_fault = vif.feed_fault; obs.expected_sequence = vif.expected_sequence;
                obs.capture_stats = vif.capture_stats; obs.feed_stats = vif.feed_stats;
                obs.stream_stalled = vif.s_valid && !vif.s_ready;
                obs.stream_frame_end = vif.s_valid && vif.s_ready && vif.s_eop;
                if (vif.rst) stalled = 0;
                else if (vif.s_valid && !vif.s_ready) begin
                    if (stalled && {vif.s_data, vif.s_keep, vif.s_sop, vif.s_eop,
                                    vif.s_mac_error, vif.s_status} !== held_beat)
                        `uvm_error("RX_STREAM_HOLD", "source changed a beat while ready was low")
                    held_beat = {vif.s_data, vif.s_keep, vif.s_sop, vif.s_eop,
                                 vif.s_mac_error, vif.s_status};
                    stalled = 1;
                end else if (vif.s_valid && vif.s_ready) stalled = 0;
                ap.write(obs);
            end
        endtask
    endclass

    class ns_rx_agent extends uvm_agent;
        `uvm_component_utils(ns_rx_agent)
        ns_rx_sequencer sequencer;
        ns_rx_driver driver;
        ns_rx_monitor monitor;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            sequencer = ns_rx_sequencer::type_id::create("sequencer", this);
            driver = ns_rx_driver::type_id::create("driver", this);
            monitor = ns_rx_monitor::type_id::create("monitor", this);
        endfunction
        function void connect_phase(uvm_phase phase);
            driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass

    class ns_rx_scoreboard extends uvm_component;
        `uvm_component_utils(ns_rx_scoreboard)
        uvm_analysis_imp_rx_expected #(ns_rx_frame_item, ns_rx_scoreboard) expected_imp;
        uvm_analysis_imp_rx_observed #(ns_rx_observation, ns_rx_scoreboard) observed_imp;
        ns_rx_expected_descriptor_t expected_descriptors[$];
        rx_stats_t expected_capture;
        feed_stats_t expected_feed;
        logic [31:0] expected_fault, expected_epoch;
        logic [63:0] expected_sequence;
        bit configured, expected_armed, have_generation;
        logic [63:0] last_generation;
        int unsigned compared_descriptors, completed_frames;
        ns_rx_observation latest;
        bit was_busy;
        int unsigned settle_after_frame;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            expected_imp = new("expected_imp", this); observed_imp = new("observed_imp", this);
        endfunction
        function void write_rx_expected(ns_rx_frame_item item);
            ns_rx_expected_descriptor_t desc;
            if (!item.completed) begin
                if (item.kind == RX_VALID) begin
                    foreach (item.locate[i]) if (i < item.message_count && item.locate[i] inside {12,500}) begin
                        desc.sequence_number = item.first_sequence + 64'(i);
                        desc.epoch = expected_epoch;
                        desc.locate = 16'(item.locate[i]);
                        desc.message_offset = 16'(64 + 38*i);
                        desc.symbol = item.locate[i] == 12 ? 64'h2020204148504c41 : 64'h2020202041544542;
                        expected_descriptors.push_back(desc);
                    end
                end
                return;
            end
            completed_frames++;
            case (item.kind)
                RX_VALID: begin
                    expected_feed.accepted_frames++;
                    expected_feed.messages_admitted += 64'(item.admitted_count());
                    expected_feed.messages_filtered += 64'(item.message_count - item.admitted_count());
                    expected_sequence += 64'(item.message_count);
                end
                RX_UNSUPPORTED: expected_feed.unsupported_frames++;
                RX_FOREIGN: expected_feed.foreign_frames++;
                RX_BAD_CHECKSUM: begin
                    expected_feed.checksums++;
                    expected_feed.invalid_frames++;
                    expected_fault |= NETTSEND_FEED_FAULT_CHECKSUM;
                    expected_epoch++;
                    expected_armed = 0;
                end
            endcase
        endfunction

        function void check_snapshot(ns_rx_observation obs);
            if (!obs.configured) return;
            if (obs.capture_stats.frames != expected_capture.frames ||
                obs.capture_stats.captured != expected_capture.captured)
                `uvm_error("RX_CAPTURE_STATS", "capture frame counters differ from accepted stream frames")
            if (obs.feed_stats != expected_feed)
                `uvm_error("RX_FEED_STATS", $sformatf("feed stats %h expected %h", obs.feed_stats, expected_feed))
            if (obs.expected_sequence != expected_sequence || obs.feed_fault != expected_fault ||
                obs.epoch != expected_epoch || obs.armed != expected_armed)
                `uvm_error("RX_STATE", $sformatf("seq=%0d/%0d fault=%h/%h epoch=%0d/%0d armed=%b/%b",
                          obs.expected_sequence, expected_sequence, obs.feed_fault, expected_fault,
                          obs.epoch, expected_epoch, obs.armed, expected_armed))
        endfunction

        function void write_rx_observed(ns_rx_observation obs);
            ns_rx_expected_descriptor_t expected;
            latest = obs;
            if (obs.rst) begin
                expected_capture = '0; expected_feed = '0; expected_fault = 0;
                expected_epoch = 0; expected_sequence = 0; expected_armed = 0;
                configured = 0; have_generation = 0; expected_descriptors.delete();
                was_busy = 0; settle_after_frame = 0;
                return;
            end
            if (obs.configured && !configured) begin
                configured = 1;
                expected_epoch = obs.epoch;
                expected_sequence = obs.expected_sequence;
                expected_armed = obs.armed;
            end
            if (obs.stream_frame_end) begin
                expected_capture.frames++;
                expected_capture.captured++;
            end
            if (obs.rx_busy) was_busy = 1;
            else if (was_busy) begin
                was_busy = 0;
                settle_after_frame = 2;
            end
            if (obs.arm && configured && expected_fault == 0) expected_armed = 1;
            if (obs.disarm) expected_armed = 0;
            if (settle_after_frame == 0 && obs.feed_fault != expected_fault)
                settle_after_frame = 2;
            if (settle_after_frame != 0) settle_after_frame--;
            else check_snapshot(obs);
            if (obs.context_value.context_generation != last_generation) begin
                if (have_generation && obs.context_value.context_generation != last_generation + 64'd1)
                    `uvm_error("RX_GENERATION", "packet context generation did not advance by one")
                last_generation = obs.context_value.context_generation;
                have_generation = 1;
                if (obs.context_value.valid) begin
                    if (expected_descriptors.size() == 0)
                        `uvm_error("RX_CONTEXT", "unexpected descriptor became visible")
                    else begin
                        expected = expected_descriptors.pop_front();
                        if (obs.context_value.descriptor.feed_sequence != expected.sequence_number ||
                            obs.context_value.descriptor.epoch != expected.epoch ||
                            obs.context_value.descriptor.stock_locate != expected.locate ||
                            obs.context_value.descriptor.message_offset != expected.message_offset ||
                            obs.context_value.descriptor.message_length != 36 ||
                            obs.context_value.descriptor.symbol != expected.symbol ||
                            obs.context_value.descriptor.message_type != 8'h41)
                            `uvm_error("RX_DESCRIPTOR", "published descriptor did not match input feed frame")
                        compared_descriptors++;
                    end
                end
            end
            if (obs.occupancy != 0 && !obs.context_value.valid)
                `uvm_error("RX_CONTEXT", "nonzero occupancy without a valid head context")
            if (settle_after_frame == 0 && !obs.rx_busy &&
                obs.tx_permitted != (!obs.rst && obs.armed && !obs.disarm &&
                                     obs.feed_fault == 0 && !obs.session_closed))
                `uvm_error("RX_TX_PERMISSION", "TX permission differs from feed state")
        endfunction

        function void report_phase(uvm_phase phase);
            if (expected_descriptors.size() != 0)
                `uvm_error("RX_DRAIN", $sformatf("%0d expected descriptors were not observed", expected_descriptors.size()))
            if (completed_frames == 0 || compared_descriptors == 0)
                `uvm_error("RX_COVERAGE", "RX stream run did not complete frames and publish descriptors")
            `uvm_info("RX_SCOREBOARD", $sformatf("checked %0d frames and %0d descriptors",
                      completed_frames, compared_descriptors), UVM_LOW)
        endfunction
    endclass

    class ns_rx_coverage extends uvm_subscriber #(ns_rx_frame_item);
        `uvm_component_utils(ns_rx_coverage)
        covergroup frame_cg with function sample(int unsigned kind, int unsigned count,
                                                   int unsigned admitted);
            option.per_instance = 1;
            outcome: coverpoint kind { bins valid = {0}; bins unsupported = {1}; bins foreign = {2}; bins bad_checksum = {3}; }
            messages: coverpoint count { bins one = {1}; bins two = {2}; bins three = {3}; }
            published: coverpoint admitted { bins none = {0}; bins some = {[1:2]}; bins all = {3}; }
            outcome_messages: cross outcome, messages;
        endgroup
        function new(string name, uvm_component parent); super.new(name, parent); frame_cg = new(); endfunction
        function void write(ns_rx_frame_item item);
            if (!item.completed) frame_cg.sample(int'(item.kind), item.message_count, item.admitted_count());
        endfunction
    endclass

    class ns_rx_env extends uvm_env;
        `uvm_component_utils(ns_rx_env)
        ns_rx_agent agent;
        ns_rx_scoreboard scoreboard;
        ns_rx_coverage coverage;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            agent = ns_rx_agent::type_id::create("agent", this);
            scoreboard = ns_rx_scoreboard::type_id::create("scoreboard", this);
            coverage = ns_rx_coverage::type_id::create("coverage", this);
        endfunction
        function void connect_phase(uvm_phase phase);
            agent.driver.expected_ap.connect(scoreboard.expected_imp);
            agent.driver.expected_ap.connect(coverage.analysis_export);
            agent.monitor.ap.connect(scoreboard.observed_imp);
        endfunction
    endclass

    `include "ns_rx_sequences.svh"
    `include "ns_rx_tests.svh"
endpackage
