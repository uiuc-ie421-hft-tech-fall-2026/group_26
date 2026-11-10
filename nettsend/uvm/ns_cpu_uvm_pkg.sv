package ns_cpu_uvm_pkg;
    import uvm_pkg::*;
    `include "uvm_macros.svh"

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

    // Contract-level checks that are portable across simulators. A later ISS
    // predictor can be added beside this checker; this slice intentionally
    // validates observed effects without duplicating the RTL implementation.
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
            if (!tr.mem_complete && (tr.mem_rmask != 0 || tr.mem_wmask != 0))
                `uvm_error("MEM_TRACE", "memory masks present without a completed memory effect")
            if (tr.mem_rmask != 0 && tr.mem_wmask != 0)
                `uvm_error("MEM_TRACE", "retirement contains both read and write masks")
        endfunction
    endclass

    class ns_cpu_env extends uvm_env;
        `uvm_component_utils(ns_cpu_env)
        ns_retire_monitor retire_mon;
        ns_in_order_scoreboard scoreboard;
        function new(string name, uvm_component parent); super.new(name, parent); endfunction
        function void build_phase(uvm_phase phase);
            super.build_phase(phase);
            retire_mon = ns_retire_monitor::type_id::create("retire_mon", this);
            scoreboard = ns_in_order_scoreboard::type_id::create("scoreboard", this);
        endfunction
        function void connect_phase(uvm_phase phase);
            retire_mon.ap.connect(scoreboard.actual_ap);
        endfunction
    endclass
endpackage
