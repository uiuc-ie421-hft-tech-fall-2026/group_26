package ns_ownership_uvm_pkg;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    import nettsend_v1_pkg::*;
    `include "uvm_macros.svh"
    `uvm_analysis_imp_decl(_owner_expected)
    `uvm_analysis_imp_decl(_owner_observed)

    class ns_owner_frame_item extends uvm_sequence_item;
        rand int unsigned frame_length;
        rand int unsigned descriptor_count;
        rand int unsigned part_length[4];
        rand byte unsigned payload[32];
        rand logic [63:0] sequence_base;
        rand logic [31:0] epoch;
        rand int unsigned response_hold;

        logic [7:0] slot;
        logic [63:0] slot_generation;
        message_descriptor_t expected_descriptor[4];

        constraint legal_frame {
            frame_length inside {[4:32]};
            frame_length % 4 == 0;
            descriptor_count inside {[1:4]};
            descriptor_count * 4 <= frame_length;
            part_length[0] + part_length[1] + part_length[2] + part_length[3] == frame_length;
            foreach (part_length[i]) {
                if (i < descriptor_count) {
                    part_length[i] inside {[4:32]};
                    part_length[i] % 4 == 0;
                } else part_length[i] == 0;
            }
            response_hold inside {[0:4]};
        }

        `uvm_object_utils(ns_owner_frame_item)
        function new(string name = "ns_owner_frame_item"); super.new(name); endfunction

        // Keep the constraint model explicit while avoiding Verilator's
        // optional external SAT-solver dependency in local runs.
        function void choose(int unsigned seed);
            int unsigned rng, words, remaining, min_extra, max_extra, extra;
            rng = seed;
            rng = rng * 32'd1664525 + 32'd1013904223;
            descriptor_count = 1 + (rng % 4);
            rng = rng * 32'd1664525 + 32'd1013904223;
            words = descriptor_count + (rng % (9 - descriptor_count));
            frame_length = words * 4;
            remaining = words - descriptor_count;
            foreach (part_length[i]) begin
                if (i < descriptor_count) begin
                    min_extra = remaining > (descriptor_count - i - 1) * 7 ?
                                remaining - (descriptor_count - i - 1) * 7 : 0;
                    max_extra = remaining < 7 ? remaining : 7;
                    rng = rng * 32'd1664525 + 32'd1013904223;
                    extra = min_extra + (rng % (max_extra - min_extra + 1));
                    part_length[i] = (1 + extra) * 4;
                    remaining -= extra;
                end else part_length[i] = 0;
            end
            foreach (payload[i]) begin
                rng = rng * 32'd1664525 + 32'd1013904223;
                payload[i] = 8'(rng >> 24);
            end
            rng = rng * 32'd1664525 + 32'd1013904223;
            sequence_base = {32'h1000_0000, rng};
            epoch = 32'h2000_0000 | (rng & 32'h000f_ffff);
            response_hold = (rng >> 8) % 5;
        endfunction
    endclass

    class ns_owner_observation extends uvm_sequence_item;
        logic rst;
        message_context_t context_value;
        logic [15:0] occupancy;
        logic generation_exhausted;
        logic response_complete;
        pkt_width_t response_width;
        pkt_fault_t response_fault;
        int unsigned response_stall;
        `uvm_object_utils(ns_owner_observation)
        function new(string name = "ns_owner_observation"); super.new(name); endfunction
    endclass

    class ns_owner_sequencer extends uvm_sequencer #(ns_owner_frame_item);
        `uvm_component_utils(ns_owner_sequencer)
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
    endclass

    class ns_owner_driver extends uvm_driver #(ns_owner_frame_item);
        `uvm_component_utils(ns_owner_driver)
        virtual ns_ownership_if vif;
        uvm_analysis_port #(ns_owner_frame_item) expected_ap;

        function new(string name, uvm_component parent);
            super.new(name, parent);
            expected_ap = new("expected_ap", this);
        endfunction

        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_ownership_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "ownership driver requires ns_ownership_if")
        endfunction

        task automatic idle_inputs();
            vif.alloc_valid = 0; vif.write_valid = 0; vif.discard_valid = 0;
            vif.group_valid = 0; vif.desc_valid = 0; vif.commit_valid = 0; vif.abort_valid = 0;
            vif.pkt_req_valid = 0; vif.pkt_rsp_ready = 0; vif.pkt_release_valid = 0;
            vif.frame_read_valid = 0; vif.frame_rsp_ready = 0;
            vif.write_keep = 0; vif.descriptor = '0; vif.pkt_req = '0; vif.pkt_release = '0;
        endtask

        task automatic wait_context(message_descriptor_t expected);
            bit found;
            found = 0;
            for (int unsigned n = 0; n < 100 && !found; n++) begin
                @(negedge vif.clk);
                found = vif.pkt_context.valid && vif.pkt_context.descriptor == expected;
            end
            if (!found)
                `uvm_fatal("OWNER_TIMEOUT", "published descriptor never became queue head")
        endtask

        task automatic send_write(ns_owner_frame_item item, int unsigned offset);
            @(negedge vif.clk);
            vif.write_slot = item.slot;
            vif.write_generation = item.slot_generation;
            vif.write_offset = 16'(offset);
            vif.write_keep = 4'b1111;
            for (int lane = 0; lane < 4; lane++)
                vif.write_data[8*lane +: 8] = item.payload[offset + lane];
            vif.write_valid = 1;
            #1;
            if (!vif.write_ready || vif.write_error)
                `uvm_fatal("OWNER_WRITE", $sformatf("write rejected slot=%0d offset=%0d", item.slot, offset))
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.write_valid = 0;
        endtask

        task automatic read_and_check(ns_owner_frame_item item, message_descriptor_t desc,
                                      int unsigned width, int unsigned offset);
            logic [31:0] expected_data;
            pkt_response_t saved_response;
            pkt_width_t pkt_width;
            int unsigned hold_count;
            expected_data = 0;
            case (width)
                1: pkt_width = NETTSEND_WIDTH_BYTE;
                2: pkt_width = NETTSEND_WIDTH_HALF;
                default: pkt_width = NETTSEND_WIDTH_WORD;
            endcase
            for (int i = 0; i < width; i++)
                expected_data = (expected_data << 8) |
                                {24'd0, item.payload[desc.message_offset + offset + i]};
            @(negedge vif.clk);
            vif.pkt_req = '{context_generation:vif.pkt_context.context_generation,
                            offset:32'(offset), width:pkt_width};
            vif.pkt_req_valid = 1;
            #1;
            if (!vif.pkt_req_ready)
                `uvm_fatal("OWNER_READ", "packet read request was not accepted")
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.pkt_req_valid = 0;
            hold_count = item.response_hold;
            if (!vif.pkt_rsp_valid)
                `uvm_fatal("OWNER_READ", "packet response missing")
            saved_response = vif.pkt_rsp;
            if (saved_response.context_generation != vif.pkt_context.context_generation ||
                saved_response.fault != NETTSEND_READ_OK || saved_response.data != expected_data)
                `uvm_error("OWNER_DATA", $sformatf("read got fault=%0d data=%08x expected=%08x",
                          saved_response.fault, saved_response.data, expected_data))
            repeat (hold_count) begin
                @(negedge vif.clk);
                if (!vif.pkt_rsp_valid || vif.pkt_rsp != saved_response)
                    `uvm_error("OWNER_HOLD", "packet response changed under backpressure")
            end
            vif.pkt_rsp_ready = 1;
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.pkt_rsp_ready = 0;
            if (vif.pkt_rsp_valid)
                `uvm_error("OWNER_REPLAY", "packet response replayed after capture")
        endtask

        task automatic release_head();
            logic [63:0] generation;
            generation = vif.pkt_context.context_generation;
            @(negedge vif.clk);
            vif.pkt_release.context_generation = generation;
            vif.pkt_release_valid = 1;
            #1;
            if (!vif.pkt_release_ready || vif.release_stale)
                `uvm_fatal("OWNER_RELEASE", "current descriptor release was rejected")
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.pkt_release_valid = 0;
            if (vif.pkt_context.context_generation != generation + 64'd1)
                `uvm_error("OWNER_GENERATION", "release did not advance context generation")
        endtask

        task automatic transact(ns_owner_frame_item item);
            int unsigned cursor, width, offset;
            logic [63:0] stale_generation;
            message_descriptor_t desc;

            @(negedge vif.clk);
            vif.alloc_valid = 1;
            #1;
            if (!vif.alloc_ready) `uvm_fatal("OWNER_ALLOC", "no slot available for serial frame sequence")
            item.slot = vif.alloc_slot;
            item.slot_generation = vif.alloc_generation;
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.alloc_valid = 0;
            send_write(item, 0);
            for (int unsigned pos = 4; pos < item.frame_length; pos += 4)
                send_write(item, pos);

            @(negedge vif.clk);
            vif.group_slot = item.slot;
            vif.group_generation = item.slot_generation;
            vif.group_size = 16'(item.descriptor_count);
            vif.group_valid = 1;
            #1;
            if (!vif.group_ready || vif.group_error)
                `uvm_fatal("OWNER_GROUP", "legal descriptor group was not reserved")
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.group_valid = 0;

            cursor = 0;
            for (int unsigned i = 0; i < item.descriptor_count; i++) begin
                desc = '0;
                desc.slot = item.slot;
                desc.slot_generation = item.slot_generation;
                desc.message_offset = 16'(cursor);
                desc.message_length = 16'(item.part_length[i]);
                desc.feed_sequence = item.sequence_base + 64'(i);
                desc.epoch = item.epoch;
                desc.message_type = 8'h41;
                desc.stock_locate = 16'(item.sequence_base + 64'(i));
                desc.symbol = 64'h2020_2041_4850_4c41;
                desc.ingress_timestamp = item.sequence_base + 64'h1000 + 64'(i);
                desc.accept_timestamp = item.sequence_base + 64'h2000 + 64'(i);
                desc.status = 32'(i);
                item.expected_descriptor[i] = desc;
                @(negedge vif.clk);
                vif.descriptor = desc;
                vif.desc_valid = 1;
                #1;
                if (!vif.desc_ready || vif.desc_error)
                    `uvm_fatal("OWNER_DESC", $sformatf("descriptor %0d was rejected", i))
                @(posedge vif.clk);
                @(negedge vif.clk);
                vif.desc_valid = 0;
                cursor += item.part_length[i];
            end

            vif.commit_valid = 1;
            #1;
            if (!vif.commit_ready) `uvm_fatal("OWNER_COMMIT", "complete group did not commit")
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.commit_valid = 0;
            expected_ap.write(item);

            for (int unsigned i = 0; i < item.descriptor_count; i++) begin
                desc = item.expected_descriptor[i];
                wait_context(desc);
                stale_generation = vif.pkt_context.context_generation;
                for (int read_index = 0; read_index < 3; read_index++) begin
                    case ($urandom_range(0, 2))
                        0: width = 1;
                        1: width = 2;
                        default: width = 4;
                    endcase
                    offset = $urandom_range(0, desc.message_length - width);
                    read_and_check(item, desc, width, offset);
                end
                release_head();
            end

            // The last live generation must become stale after its release.
            @(negedge vif.clk);
            vif.pkt_req = '{context_generation:stale_generation, offset:32'd0,
                            width:NETTSEND_WIDTH_BYTE};
            vif.pkt_req_valid = 1;
            #1;
            if (!vif.pkt_req_ready) `uvm_fatal("OWNER_STALE", "stale request was not accepted")
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.pkt_req_valid = 0;
            if (!vif.pkt_rsp_valid || vif.pkt_rsp.fault != NETTSEND_READ_STALE || vif.pkt_rsp.data != 0)
                `uvm_error("OWNER_STALE", "stale request did not return a zero-data fault")
            vif.pkt_rsp_ready = 1;
            @(posedge vif.clk);
            @(negedge vif.clk);
            vif.pkt_rsp_ready = 0;
            if (vif.occupancy != 0 || vif.pkt_context.valid)
                `uvm_error("OWNER_DRAIN", "queue was not empty after all descriptor releases")
        endtask

        task run_phase(uvm_phase phase);
            ns_owner_frame_item item;
            idle_inputs();
            forever begin
                seq_item_port.get_next_item(item);
                transact(item);
                seq_item_port.item_done();
            end
        endtask
    endclass

    class ns_owner_monitor extends uvm_monitor;
        `uvm_component_utils(ns_owner_monitor)
        virtual ns_ownership_if vif;
        uvm_analysis_port #(ns_owner_observation) ap;
        pkt_width_t pending_width;
        int unsigned stalled_cycles;
        bit was_stalled;
        pkt_response_t held_response;

        function new(string name, uvm_component parent);
            super.new(name, parent); ap = new("ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_ownership_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "ownership monitor requires ns_ownership_if")
        endfunction
        task run_phase(uvm_phase phase);
            ns_owner_observation obs;
            forever begin
                @(posedge vif.clk);
                obs = ns_owner_observation::type_id::create("obs");
                obs.rst = vif.rst;
                obs.context_value = vif.pkt_context;
                obs.occupancy = vif.occupancy;
                obs.generation_exhausted = vif.generation_exhausted;
                obs.response_complete = !vif.rst && vif.pkt_rsp_valid && vif.pkt_rsp_ready;
                obs.response_width = pending_width;
                obs.response_fault = vif.pkt_rsp.fault;
                obs.response_stall = stalled_cycles;
                if (vif.rst) begin
                    was_stalled = 0;
                    stalled_cycles = 0;
                end else begin
                    if (vif.pkt_req_valid && vif.pkt_req_ready)
                        pending_width = vif.pkt_req.width;
                    if (vif.pkt_rsp_valid && !vif.pkt_rsp_ready) begin
                        if (was_stalled && vif.pkt_rsp != held_response)
                            `uvm_error("OWNER_PROTOCOL", "response payload changed while stalled")
                        held_response = vif.pkt_rsp;
                        was_stalled = 1;
                        stalled_cycles++;
                    end else if (vif.pkt_rsp_valid && vif.pkt_rsp_ready) begin
                        was_stalled = 0;
                        stalled_cycles = 0;
                    end
                end
                ap.write(obs);
            end
        endtask
    endclass

    class ns_owner_agent extends uvm_agent;
        `uvm_component_utils(ns_owner_agent)
        ns_owner_sequencer sequencer;
        ns_owner_driver driver;
        ns_owner_monitor monitor;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            sequencer = ns_owner_sequencer::type_id::create("sequencer", this);
            driver = ns_owner_driver::type_id::create("driver", this);
            monitor = ns_owner_monitor::type_id::create("monitor", this);
        endfunction
        function void connect_phase(uvm_phase phase);
            driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass

    class ns_owner_scoreboard extends uvm_component;
        `uvm_component_utils(ns_owner_scoreboard)
        uvm_analysis_imp_owner_expected #(ns_owner_frame_item, ns_owner_scoreboard) expected_imp;
        uvm_analysis_imp_owner_observed #(ns_owner_observation, ns_owner_scoreboard) observed_imp;
        message_descriptor_t expected_descriptors[$];
        logic [63:0] expected_generation;
        bit initialized;
        int unsigned checked_heads;
        function new(string name, uvm_component parent);
            super.new(name, parent);
            expected_imp = new("expected_imp", this);
            observed_imp = new("observed_imp", this);
        endfunction
        function void write_owner_expected(ns_owner_frame_item item);
            for (int unsigned i = 0; i < item.descriptor_count; i++)
                expected_descriptors.push_back(item.expected_descriptor[i]);
        endfunction
        function void write_owner_observed(ns_owner_observation obs);
            message_descriptor_t expected;
            if (obs.rst) begin
                expected_generation = 0;
                initialized = 1;
                expected_descriptors.delete();
                return;
            end
            if (!initialized) begin
                expected_generation = obs.context_value.context_generation;
                initialized = 1;
            end
            if (obs.context_value.context_generation != expected_generation) begin
                if (obs.context_value.context_generation != expected_generation + 64'd1)
                    `uvm_error("OWNER_GENERATION", $sformatf("generation jumped from %0d to %0d",
                              expected_generation, obs.context_value.context_generation))
                expected_generation = obs.context_value.context_generation;
                if (obs.context_value.valid) begin
                    if (expected_descriptors.size() == 0)
                        `uvm_error("OWNER_UNEXPECTED", "context became visible without a committed descriptor")
                    else begin
                        expected = expected_descriptors.pop_front();
                        if (obs.context_value.descriptor != expected)
                            `uvm_error("OWNER_DESCRIPTOR", "visible descriptor differs from committed transaction")
                        checked_heads++;
                    end
                end
            end
            if (obs.context_value.valid != (obs.occupancy != 0))
                `uvm_error("OWNER_VALID", "context valid does not match queue occupancy")
            if (obs.generation_exhausted)
                `uvm_error("OWNER_EXHAUST", "random legal traffic unexpectedly exhausted a generation")
        endfunction
        function void report_phase(uvm_phase phase);
            super.report_phase(phase);
            if (expected_descriptors.size() != 0)
                `uvm_error("OWNER_DRAIN", $sformatf("%0d expected descriptors were never observed", expected_descriptors.size()))
            if (checked_heads == 0)
                `uvm_error("OWNER_COVERAGE", "scoreboard observed no published descriptors")
            `uvm_info("OWNER_SCOREBOARD", $sformatf("checked %0d published descriptor heads", checked_heads), UVM_LOW)
        endfunction
    endclass

    class ns_owner_coverage extends uvm_component;
        `uvm_component_utils(ns_owner_coverage)
        uvm_analysis_imp_owner_expected #(ns_owner_frame_item, ns_owner_coverage) expected_imp;
        uvm_analysis_imp_owner_observed #(ns_owner_observation, ns_owner_coverage) observed_imp;

        covergroup frame_cg with function sample(int unsigned length, int unsigned count);
            option.per_instance = 1;
            frame_length: coverpoint length {
                bins short_frame = {[4:8]}; bins medium_frame = {[12:20]}; bins long_frame = {[24:32]};
            }
            descriptors: coverpoint count { bins one = {1}; bins few = {2}; bins many = {[3:4]}; }
            length_by_count: cross frame_length, descriptors;
        endgroup
        covergroup queue_cg with function sample(int unsigned occupancy);
            option.per_instance = 1;
            depth: coverpoint occupancy {
                bins empty = {0}; bins one = {1}; bins low_load = {[2:4]}; bins busy = {[5:16]};
            }
        endgroup
        covergroup response_cg with function sample(int unsigned width, int unsigned fault,
                                                       int unsigned stall);
            option.per_instance = 1;
            access_width: coverpoint width { bins byte_access = {1}; bins half_access = {2}; bins word_access = {4}; }
            result: coverpoint fault { bins success = {0}; bins bounds = {4}; bins stale = {5}; }
            response_stall: coverpoint stall { bins none = {0}; bins short = {[1:2]}; bins long = {[3:$]}; }
            width_result: cross access_width, result;
        endgroup

        function new(string name, uvm_component parent);
            super.new(name, parent);
            expected_imp = new("expected_imp", this);
            observed_imp = new("observed_imp", this);
            frame_cg = new(); queue_cg = new(); response_cg = new();
        endfunction
        function void write_owner_expected(ns_owner_frame_item item);
            frame_cg.sample(item.frame_length, item.descriptor_count);
        endfunction
        function void write_owner_observed(ns_owner_observation obs);
            if (!obs.rst) begin
                queue_cg.sample(obs.occupancy);
                if (obs.response_complete)
                    response_cg.sample(int'(obs.response_width), int'(obs.response_fault), obs.response_stall);
            end
        endfunction
    endclass

    class ns_owner_env extends uvm_env;
        `uvm_component_utils(ns_owner_env)
        ns_owner_agent agent;
        ns_owner_scoreboard scoreboard;
        ns_owner_coverage coverage;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            agent = ns_owner_agent::type_id::create("agent", this);
            scoreboard = ns_owner_scoreboard::type_id::create("scoreboard", this);
            coverage = ns_owner_coverage::type_id::create("coverage", this);
        endfunction
        function void connect_phase(uvm_phase phase);
            agent.driver.expected_ap.connect(scoreboard.expected_imp);
            agent.driver.expected_ap.connect(coverage.expected_imp);
            agent.monitor.ap.connect(scoreboard.observed_imp);
            agent.monitor.ap.connect(coverage.observed_imp);
        endfunction
    endclass

    `include "ns_ownership_sequences.svh"
    `include "ns_ownership_tests.svh"
endpackage
