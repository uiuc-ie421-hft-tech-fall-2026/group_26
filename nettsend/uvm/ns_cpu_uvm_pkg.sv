package ns_cpu_uvm_pkg;
    timeunit 1ns;
    timeprecision 1ps;
    import uvm_pkg::*;
    `include "uvm_macros.svh"
    `uvm_analysis_imp_decl(_mem)
    `uvm_analysis_imp_decl(_pkt)
    `uvm_analysis_imp_decl(_ret)

    // A retirement record is deliberately based on the documented core_trace_t
    // contract, rather than re-decoding instructions in the testbench.
    class ns_retire_item extends uvm_sequence_item;
        rand logic [63:0] order;
        rand logic [31:0] pc, next_pc, inst;
        rand logic reg_write;
        rand logic [4:0] rd;
        rand logic [31:0] rd_data;
        rand logic mem_complete;
        rand logic [31:0] mem_addr, mem_write_data, mem_read_data;
        rand logic [3:0] mem_rmask, mem_wmask;
        rand logic pkt_read, pkt_pop, ticket_enqueue;
        rand logic [31:0] pkt_offset;

        `uvm_object_utils_begin(ns_retire_item)
            `uvm_field_int(order, UVM_DEFAULT)
            `uvm_field_int(pc, UVM_DEFAULT)
            `uvm_field_int(next_pc, UVM_DEFAULT)
            `uvm_field_int(inst, UVM_DEFAULT)
            `uvm_field_int(reg_write, UVM_DEFAULT)
            `uvm_field_int(rd, UVM_DEFAULT)
            `uvm_field_int(rd_data, UVM_DEFAULT)
            `uvm_field_int(mem_complete, UVM_DEFAULT)
            `uvm_field_int(mem_addr, UVM_DEFAULT)
            `uvm_field_int(mem_rmask, UVM_DEFAULT)
            `uvm_field_int(mem_wmask, UVM_DEFAULT)
            `uvm_field_int(mem_write_data, UVM_DEFAULT)
            `uvm_field_int(mem_read_data, UVM_DEFAULT)
            `uvm_field_int(pkt_read, UVM_DEFAULT)
            `uvm_field_int(pkt_pop, UVM_DEFAULT)
            `uvm_field_int(ticket_enqueue, UVM_DEFAULT)
            `uvm_field_int(pkt_offset, UVM_DEFAULT)
        `uvm_object_utils_end

        function new(string name = "ns_retire_item"); super.new(name); endfunction
    endclass

    class ns_retire_monitor extends uvm_monitor;
        `uvm_component_utils(ns_retire_monitor)
        virtual ns_cpu_if vif;
        uvm_analysis_port #(ns_retire_item) ap;

        function new(string name, uvm_component parent);
            super.new(name, parent); ap = new("ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "ns_cpu_if was not configured")
        endfunction
        task run_phase(uvm_phase phase);
            ns_retire_item tr;
            forever begin
                @(posedge vif.clk);
                if (!vif.rst && vif.trace_valid) begin
                    tr = ns_retire_item::type_id::create("tr", this);
                    tr.order = vif.trace_order; tr.pc = vif.trace_pc;
                    tr.next_pc = vif.trace_next_pc; tr.inst = vif.trace_inst;
                    tr.reg_write = vif.trace_reg_write; tr.rd = vif.trace_rd;
                    tr.rd_data = vif.trace_rd_data; tr.mem_complete = vif.trace_mem_complete;
                    tr.mem_addr = vif.trace_mem_addr; tr.mem_rmask = vif.trace_mem_rmask;
                    tr.mem_wmask = vif.trace_mem_wmask; tr.mem_write_data = vif.trace_mem_write_data;
                    tr.mem_read_data = vif.trace_mem_read_data; tr.pkt_read = vif.trace_pkt_read;
                    tr.pkt_pop = vif.trace_pkt_pop; tr.ticket_enqueue = vif.trace_ticket_enqueue;
                    tr.pkt_offset = vif.trace_pkt_offset;
                    ap.write(tr);
                end
            end
        endtask
    endclass

    // Online contract checks complement the offline ISS comparison.
    class ns_in_order_scoreboard extends uvm_component;
        `uvm_component_utils(ns_in_order_scoreboard)
        uvm_analysis_imp #(ns_retire_item, ns_in_order_scoreboard) actual_ap;
        virtual ns_cpu_if vif;
        bit seen_retirement;
        logic [63:0] next_order;
        function new(string name, uvm_component parent);
            super.new(name, parent); actual_ap = new("actual_ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "ns_cpu_if was not configured")
        endfunction
        task run_phase(uvm_phase phase);
            forever begin
                @(posedge vif.clk);
                if (vif.rst) begin
                    // The core contract restarts dynamic instruction order on
                    // reset; pending monitor/scoreboard state must do likewise.
                    seen_retirement = 0;
                    next_order = 0;
                end
            end
        endtask
        function void write(ns_retire_item tr);
            if (!seen_retirement) begin
                if (tr.order != 0)
                    `uvm_error("RETIRE_ORDER", $sformatf("first order is %0d, expected 0", tr.order))
                seen_retirement = 1;
            end else if (tr.order != next_order)
                `uvm_error("RETIRE_ORDER", $sformatf("order %0d, expected %0d", tr.order, next_order))
            next_order = tr.order + 1;
            if (tr.reg_write && tr.rd == 0)
                `uvm_error("X0_WRITE", "retirement claims a write to x0")
            if (tr.mem_complete && tr.mem_rmask != 0 && tr.mem_wmask != 0)
                `uvm_error("MEM_TRACE", "retirement contains both read and write masks")
        endfunction
    endclass

    // Export one reset epoch for an independent post-simulation ISS comparison.
    class ns_iss_logger extends uvm_component;
        `uvm_component_utils(ns_iss_logger)
        uvm_analysis_imp #(ns_retire_item, ns_iss_logger) actual_ap;
        virtual ns_cpu_if vif;
        string trace_path = "uvm_trace.csv";
        string csr_path = "uvm_csr.csv";
        string status_path = "uvm_status.csv";
        logic [63:0] cycle_reset_value = 0, instret_reset_value = 0;
        logic [63:0] cycles, retired;
        int trace_fd, csr_fd;
        bit saw_activity, reset_reported, stopped_on_jal;
        bit restart_on_reset = 0;

        function new(string name, uvm_component parent);
            super.new(name, parent); actual_ap = new("actual_ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "ns_cpu_if was not configured")
            void'(uvm_config_db#(string)::get(this, "", "trace_path", trace_path));
            void'(uvm_config_db#(string)::get(this, "", "csr_path", csr_path));
            void'(uvm_config_db#(string)::get(this, "", "status_path", status_path));
            void'(uvm_config_db#(logic [63:0])::get(this, "", "cycle_reset_value", cycle_reset_value));
            void'(uvm_config_db#(logic [63:0])::get(this, "", "instret_reset_value", instret_reset_value));
            void'(uvm_config_db#(bit)::get(this, "", "restart_on_reset", restart_on_reset));
            open_logs();
            cycles = cycle_reset_value; retired = instret_reset_value;
        endfunction
        function void open_logs();
            trace_fd = $fopen(trace_path, "w");
            csr_fd = $fopen(csr_path, "w");
            if (!trace_fd || !csr_fd) `uvm_fatal("ISS_LOG", "cannot open ISS output files")
            $fwrite(trace_fd, "order,pc,next_pc,inst,rd,rd_wdata,mem_addr,mem_rmask,mem_wmask,mem_wdata,mem_rdata,pkt_pop\n");
            $fwrite(csr_fd, "order,cycle,instret\n");
        endfunction
        task run_phase(uvm_phase phase);
            forever begin
                @(posedge vif.clk);
                if (vif.rst) begin
                    if (saw_activity && !reset_reported) begin
                        if (restart_on_reset) begin
                            $fclose(trace_fd); $fclose(csr_fd);
                            open_logs();
                            saw_activity = 0;
                            stopped_on_jal = 0;
                        end else begin
                            `uvm_error("ISS_RESET", "ISS logging supports one reset epoch per run")
                            reset_reported = 1;
                        end
                    end
                    cycles = cycle_reset_value; retired = instret_reset_value;
                end else begin
                    if (vif.event_csr_sample) begin
                        saw_activity = 1;
                        $fwrite(csr_fd, "%0d,%016x,%016x\n", vif.event_csr_order, cycles, retired);
                    end
                    if (vif.trace_valid) retired++;
                    cycles++;
                end
            end
        endtask
        function void write(ns_retire_item tr);
            saw_activity = 1;
            if (tr.inst == 32'h0000006f) stopped_on_jal = 1;
            $fwrite(trace_fd, "%0d,%08x,%08x,%08x,%0d,%08x,%08x,%x,%x,%08x,%08x,%0d\n",
                tr.order, tr.pc, tr.next_pc, tr.inst, tr.reg_write ? tr.rd : 0,
                tr.reg_write ? tr.rd_data : 0, tr.mem_complete ? tr.mem_addr : 0,
                tr.mem_complete ? tr.mem_rmask : 0, tr.mem_complete ? tr.mem_wmask : 0,
                (tr.mem_complete && |tr.mem_wmask) ? tr.mem_write_data : 0,
                (tr.mem_complete && |tr.mem_rmask) ? tr.mem_read_data : 0, tr.pkt_pop);
        endfunction
        function void report_phase(uvm_phase phase);
            int fd;
            fd = $fopen(status_path, "w");
            if (!fd) `uvm_fatal("ISS_LOG", "cannot open ISS status file")
            $fwrite(fd, "halted,code,pc,inst,value,terminator,reset_interrupted\n");
            $fwrite(fd, "%0d,%0d,%08x,%08x,%08x,%0d,%0d\n", vif.halted,
                vif.fault_code, vif.fault_pc, vif.fault_inst, vif.fault_value,
                stopped_on_jal, reset_reported);
            $fclose(fd); $fclose(trace_fd); $fclose(csr_fd);
        endfunction
    endclass

    // Configuration deliberately models the response protocol rather than a
    // cache: one request is held by the core until one response arrives.
    class ns_memory_cfg extends uvm_object;
        rand int unsigned min_latency = 0;
        rand int unsigned max_latency = 8;
        bit inject_error = 0;
        logic [31:0] error_address = '0;
        logic [31:0] error_mask = 32'hffff_ffff;
        int unsigned seed = 1;
        constraint valid_latency { min_latency <= max_latency; }
        `uvm_object_utils_begin(ns_memory_cfg)
            `uvm_field_int(min_latency, UVM_DEFAULT)
            `uvm_field_int(max_latency, UVM_DEFAULT)
            `uvm_field_int(inject_error, UVM_DEFAULT)
            `uvm_field_int(error_address, UVM_DEFAULT)
            `uvm_field_int(error_mask, UVM_DEFAULT)
            `uvm_field_int(seed, UVM_DEFAULT)
        `uvm_object_utils_end
        function new(string name = "ns_memory_cfg"); super.new(name); endfunction
    endclass

    // Packet frames are supplied by a later test or sequence. No sequence is
    // installed by this environment, so existing tests see an empty window.
    class ns_packet_item extends uvm_sequence_item;
        rand byte unsigned data[];
        constraint frame_size { data.size() inside {[1:2048]}; }
        `uvm_object_utils(ns_packet_item)
        function new(string name = "ns_packet_item"); super.new(name); endfunction
    endclass

    class ns_packet_sequencer extends uvm_sequencer #(ns_packet_item);
        `uvm_component_utils(ns_packet_sequencer)
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
    endclass

    class ns_packet_driver extends uvm_driver #(ns_packet_item);
        `uvm_component_utils(ns_packet_driver)
        virtual ns_cpu_if vif;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "packet driver requires ns_cpu_if")
        endfunction
        function void load_frame(ns_packet_item item);
            if (vif.packet_count >= vif.MAX_PACKET_FRAMES)
                `uvm_fatal("PKT_CAPACITY", "packet fixture is full")
            if (item.data.size() > vif.MAX_PACKET_BYTES)
                `uvm_fatal("PKT_SIZE", "packet exceeds fixture capacity")
            for (int unsigned i = 0; i < item.data.size(); i++)
                vif.load_packet_byte(vif.packet_count, i, item.data[i]);
            vif.publish_packet(item.data.size());
        endfunction
        task run_phase(uvm_phase phase);
            ns_packet_item item;
            forever begin
                seq_item_port.get_next_item(item);
                load_frame(item);
                seq_item_port.item_done();
            end
        endtask
    endclass

    class ns_packet_event extends uvm_sequence_item;
        logic [63:0] order;
        logic [15:0] addr, length;
        logic [31:0] data;
        bit valid, read_event, pop_event;
        `uvm_object_utils(ns_packet_event)
        function new(string name = "ns_packet_event"); super.new(name); endfunction
    endclass

    class ns_packet_monitor extends uvm_monitor;
        `uvm_component_utils(ns_packet_monitor)
        virtual ns_cpu_if vif;
        uvm_analysis_port #(ns_packet_event) ap;
        function new(string name, uvm_component parent);
            super.new(name, parent); ap = new("ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "packet monitor requires ns_cpu_if")
        endfunction
        task run_phase(uvm_phase phase);
            ns_packet_event item;
            forever begin
                @(posedge vif.clk);
                if (!vif.rst && (vif.event_pkt_read || vif.event_pkt_pop)) begin
                    item = ns_packet_event::type_id::create("item", this);
                    item.order = vif.event_pkt_order;
                    item.addr = vif.pkt_addr;
                    item.data = vif.pkt_rdata;
                    item.valid = vif.pkt_valid;
                    item.length = vif.pkt_len;
                    item.read_event = vif.event_pkt_read;
                    item.pop_event = vif.event_pkt_pop;
                    ap.write(item);
                end
            end
        endtask
    endclass

    class ns_packet_agent extends uvm_agent;
        `uvm_component_utils(ns_packet_agent)
        ns_packet_sequencer sequencer;
        ns_packet_driver driver;
        ns_packet_monitor monitor;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            monitor = ns_packet_monitor::type_id::create("monitor", this);
            if (get_is_active() == UVM_ACTIVE) begin
                sequencer = ns_packet_sequencer::type_id::create("sequencer", this);
                driver = ns_packet_driver::type_id::create("driver", this);
            end
        endfunction
        function void connect_phase(uvm_phase phase);
            if (get_is_active() == UVM_ACTIVE)
                driver.seq_item_port.connect(sequencer.seq_item_export);
        endfunction
    endclass

    class ns_memory_event extends uvm_sequence_item;
        logic [31:0] addr, wdata, rdata;
        logic [3:0] rmask, wmask;
        bit error;
        `uvm_object_utils(ns_memory_event)
        function new(string name = "ns_memory_event"); super.new(name); endfunction
    endclass

    class ns_data_monitor extends uvm_monitor;
        `uvm_component_utils(ns_data_monitor)
        virtual ns_cpu_if vif;
        uvm_analysis_port #(ns_memory_event) ap;
        function new(string name, uvm_component parent);
            super.new(name, parent); ap = new("ap", this);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "data monitor requires ns_cpu_if")
        endfunction
        task run_phase(uvm_phase phase);
            ns_memory_event item;
            forever begin
                @(posedge vif.clk);
                if (!vif.rst && vif.dmem_resp) begin
                    item = ns_memory_event::type_id::create("item", this);
                    item.addr = vif.dmem_addr;
                    item.rmask = vif.dmem_rmask;
                    item.wmask = vif.dmem_wmask;
                    item.wdata = vif.dmem_wdata;
                    item.rdata = vif.dmem_rdata;
                    item.error = vif.dmem_error;
                    ap.write(item);
                end
            end
        endtask
    endclass

    // Active responder for either of the current simple request/response ports.
    // Its byte-addressed store is public so a test can preload instructions and
    // data without relying on a simulator-specific memory backdoor.
    class ns_memory_agent extends uvm_agent;
        `uvm_component_utils(ns_memory_agent)
        virtual ns_cpu_if vif;
        ns_memory_cfg cfg;
        bit is_imem;
        ns_data_monitor monitor;
        typedef longint unsigned address_t;
        protected byte unsigned memory[address_t];
        protected bit pending;
        protected logic [31:0] pending_addr, pending_wdata;
        protected logic [3:0] pending_rmask, pending_wmask;
        protected int unsigned cycles_left, rng;

        function new(string name, uvm_component parent);
            super.new(name, parent);
        endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            if (!is_imem) monitor = ns_data_monitor::type_id::create("monitor", this);
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", vif))
                `uvm_fatal("NOVIF", "ns_cpu_if was not configured")
            if (!uvm_config_db#(ns_memory_cfg)::get(this, "", "cfg", cfg))
                cfg = ns_memory_cfg::type_id::create("cfg");
            if (cfg.min_latency > cfg.max_latency)
                `uvm_fatal("MEM_CFG", "min_latency must not exceed max_latency")
        endfunction

        function void write_byte(logic [31:0] address, byte unsigned value);
            memory[address_t'(address)] = value;
        endfunction
        function byte unsigned read_byte(logic [31:0] address);
            if (memory.exists(address_t'(address)))
                return memory[address_t'(address)];
            return '0;
        endfunction
        function void write_word(logic [31:0] address, logic [31:0] value,
                                 logic [3:0] strobe = 4'hf);
            logic [31:0] base;
            base = {address[31:2], 2'b00};
            for (int i = 0; i < 4; i++)
                if (strobe[i]) write_byte(base + i, value[8*i +: 8]);
        endfunction
        function logic [31:0] read_word(logic [31:0] address);
            logic [31:0] result;
            logic [31:0] base;
            base = {address[31:2], 2'b00};
            for (int i = 0; i < 4; i++) result[8*i +: 8] = read_byte(base + i);
            return result;
        endfunction
        function bit error_for(logic [31:0] address);
            return cfg.inject_error && ((address & cfg.error_mask) ==
                                        (cfg.error_address & cfg.error_mask));
        endfunction
        function int unsigned next_delay();
            rng = (rng * 32'd1103515245) + 32'd12345;
            return cfg.min_latency + (rng % (cfg.max_latency - cfg.min_latency + 1));
        endfunction
        task drive_idle();
            if (is_imem) begin
                vif.imem_resp = 0; vif.imem_error = 0; vif.imem_rdata = '0;
            end else begin
                vif.dmem_resp = 0; vif.dmem_error = 0; vif.dmem_rdata = '0;
            end
        endtask
        task capture_request();
            if (is_imem) begin
                pending_addr = vif.imem_addr; pending_rmask = vif.imem_rmask;
                pending_wmask = '0; pending_wdata = '0;
            end else begin
                pending_addr = vif.dmem_addr; pending_rmask = vif.dmem_rmask;
                pending_wmask = vif.dmem_wmask; pending_wdata = vif.dmem_wdata;
            end
            cycles_left = next_delay();
            pending = 1;
        endtask
        task respond();
            logic error;
            error = error_for(pending_addr);
            if (is_imem) begin
                vif.imem_rdata = error ? '0 : read_word(pending_addr);
                vif.imem_error = error; vif.imem_resp = 1;
            end else begin
                vif.dmem_rdata = error ? '0 : read_word(pending_addr);
                vif.dmem_error = error; vif.dmem_resp = 1;
            end
            pending = 0;
        endtask
        task run_phase(uvm_phase phase);
            bit request_active;
            rng = (cfg.seed == 0) ? 1 : cfg.seed;
            drive_idle();
            // Drive at negedge, giving the DUT a full half cycle before its
            // posedge sample and avoiding active-region races with RTL.
            fork
                forever begin
                    // Commit only at the edge that consumes the response. A reset
                    // asserted before that edge cancels even a presented store.
                    @(posedge vif.clk);
                    if (!is_imem && !vif.rst && vif.dmem_resp && !vif.dmem_error && |pending_wmask)
                        write_word(pending_addr, pending_wdata, pending_wmask);
                end
                forever begin
                    @(negedge vif.clk);
                    drive_idle();
                    if (vif.rst) begin
                        pending = 0;
                        continue; // reset cancels an accepted request; RAM remains.
                    end
                    if (pending) begin
                        if (cycles_left == 0) respond();
                        else cycles_left--;
                    end else begin
                        request_active = is_imem ? (|vif.imem_rmask) :
                                          (|vif.dmem_rmask || |vif.dmem_wmask);
                        if (request_active) capture_request();
                    end
                end
            join
        endtask
    endclass

    `include "ns_cpu_effect_scoreboard.svh"
    `include "ns_cpu_coverage.svh"

    class ns_imem_agent extends ns_memory_agent;
        `uvm_component_utils(ns_imem_agent)
        function new(string name, uvm_component parent);
            super.new(name, parent); is_imem = 1;
        endfunction
    endclass

    class ns_dmem_agent extends ns_memory_agent;
        `uvm_component_utils(ns_dmem_agent)
        function new(string name, uvm_component parent);
            super.new(name, parent); is_imem = 0;
        endfunction
    endclass

    class ns_cpu_virtual_sequencer extends uvm_sequencer #(uvm_sequence_item);
        `uvm_component_utils(ns_cpu_virtual_sequencer)
        ns_imem_agent imem_agent;
        ns_dmem_agent dmem_agent;
        ns_packet_sequencer packet_sequencer;
        virtual ns_cpu_if vif;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
    endclass

    class ns_cpu_env extends uvm_env;
        `uvm_component_utils(ns_cpu_env)
        ns_retire_monitor retire_mon;
        ns_in_order_scoreboard scoreboard;
        ns_iss_logger iss_logger;
        ns_cpu_coverage coverage;
        ns_cpu_effect_scoreboard effect_scoreboard;
        ns_imem_agent imem_agent;
        ns_dmem_agent dmem_agent;
        ns_packet_agent packet_agent;
        ns_cpu_virtual_sequencer virtual_sequencer;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            retire_mon = ns_retire_monitor::type_id::create("retire_mon", this);
            scoreboard = ns_in_order_scoreboard::type_id::create("scoreboard", this);
            iss_logger = ns_iss_logger::type_id::create("iss_logger", this);
            coverage = ns_cpu_coverage::type_id::create("coverage", this);
            effect_scoreboard = ns_cpu_effect_scoreboard::type_id::create("effect_scoreboard", this);
            imem_agent = ns_imem_agent::type_id::create("imem_agent", this);
            dmem_agent = ns_dmem_agent::type_id::create("dmem_agent", this);
            packet_agent = ns_packet_agent::type_id::create("packet_agent", this);
            virtual_sequencer = ns_cpu_virtual_sequencer::type_id::create("virtual_sequencer", this);
        endfunction
        function void connect_phase(uvm_phase phase);
            retire_mon.ap.connect(scoreboard.actual_ap);
            retire_mon.ap.connect(iss_logger.actual_ap);
            retire_mon.ap.connect(coverage.analysis_export);
            retire_mon.ap.connect(effect_scoreboard.retire_ap);
            dmem_agent.monitor.ap.connect(effect_scoreboard.mem_ap);
            packet_agent.monitor.ap.connect(effect_scoreboard.pkt_ap);
            virtual_sequencer.imem_agent = imem_agent;
            virtual_sequencer.dmem_agent = dmem_agent;
            virtual_sequencer.packet_sequencer = packet_agent.sequencer;
            if (!uvm_config_db#(virtual ns_cpu_if)::get(this, "", "vif", virtual_sequencer.vif))
                `uvm_fatal("NOVIF", "virtual sequencer requires ns_cpu_if")
        endfunction
    endclass

    `include "ns_cpu_sequences.svh"
    `include "ns_cpu_tests.svh"
endpackage
